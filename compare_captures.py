"""Compare two AudioProfiler reports using the Python standard library."""

import argparse
import csv
import math
from dataclasses import dataclass, field
from pathlib import Path


@dataclass(frozen=True)
class Counts:
    calls: int
    peak: int


ZERO = Counts(0, 0)
LOSS_COUNTERS = {"asset_limit", "call_limit", "owner_limit", "off_thread", "missing_sound"}


@dataclass
class Capture:
    identifier: str = ""
    seconds: float = 0.0
    window_ms: int = 0
    observed: int = 0
    recorded: int = 0
    filters: tuple = ()
    hooks: dict = field(default_factory=dict)
    counters: dict = field(default_factory=dict)
    api: dict = field(default_factory=dict)
    owners: dict = field(default_factory=dict)


def load(path):
    report = Capture()
    with path.open(encoding="utf-8-sig", newline="") as handle:
        rows = csv.reader(handle, delimiter="\t", strict=True)
        if next(rows, []) != ["format", "AudioProfiler", "1"]:
            raise ValueError(f"{path}: unsupported AudioProfiler format")
        try:
            kind, identifier, _, duration, _, window, observed, recorded, _, asset_filter, owner_filter = next(rows)
            if kind != "session":
                raise ValueError("missing session row")
            report.identifier = identifier
            report.seconds = float(duration) / 1000 if duration else 0
            report.window_ms = int(window)
            report.observed, report.recorded = int(observed), int(recorded)
            report.filters = (asset_filter, owner_filter)
            if not math.isfinite(report.seconds) or report.seconds <= 0:
                raise ValueError("capture has no positive, valid duration")
            for kind, *data in rows:
                if kind == "hook":
                    api, _, status, _ = data
                    report.hooks[api] = status
                elif kind == "counter":
                    counter, count, _ = data
                    report.counters[counter] = int(count)
                elif kind == "api":
                    asset, _, api, calls, _, _, peak, *_ = data
                    report.api[asset, api] = Counts(int(calls), int(peak))
                elif kind == "owner":
                    asset, api, owner, owner_class, calls, _, _, peak, *_ = data
                    report.owners[asset, api, owner, owner_class] = Counts(int(calls), int(peak))
                else:
                    raise ValueError(f"unknown record type {kind!r}")
            if sum(counts.calls for counts in report.api.values()) != report.recorded or not report.hooks:
                raise ValueError("incomplete or inconsistent report")
        except (ValueError, StopIteration) as error:
            raise ValueError(f"{path}:{rows.line_num}: {error or 'missing session row'}") from error
    return report


def print_quality(report):
    print(f"{report.identifier}: {report.seconds:.3f} s, "
          f"{report.recorded}/{report.observed} calls recorded")
    failed = sorted(api for api, status in report.hooks.items() if status != "OK")
    if failed:
        print("  Hook failures: " + ", ".join(failed))
    if not report.recorded:
        print("  Empty capture. Check hook status and run a positive sound control.")
    losses = sorted(f"{key}={value}" for key, value in report.counters.items()
                    if key in LOSS_COUNTERS or key.startswith("error."))
    if losses:
        print("  Losses or errors: " + ", ".join(losses))


def print_changes(before, after, before_rows, after_rows, comparable):
    differences = []
    unavailable = set()
    for key in before_rows.keys() | after_rows.keys():
        if key[1] not in comparable:
            unavailable.add(key[1])
            continue
        old, new = before_rows.get(key, ZERO), after_rows.get(key, ZERO)
        old_rate, new_rate = old.calls / before.seconds, new.calls / after.seconds
        rate_delta = new_rate - old_rate
        peak_delta = new.peak - old.peak
        if old != new or abs(rate_delta) >= 0.0005:
            differences.append((key, old, new, old_rate, new_rate, rate_delta, peak_delta))

    columns = "asset | API | owner | class" if before_rows is before.owners else "asset | API"
    print(f"  calls | calls/s (delta) | max calls/{after.window_ms} ms (delta) | {columns}")
    for key, old, new, old_rate, new_rate, rate_delta, peak_delta in sorted(
        differences, key=lambda row: (-abs(row[6]), -abs(row[5]), row[0])
    ):
        print(f"  {old.calls} -> {new.calls} | {old_rate:.3f} -> {new_rate:.3f} ({rate_delta:+.3f}) | "
              f"{old.peak} -> {new.peak} ({peak_delta:+d}) | " + " | ".join(key))
    if not differences:
        print("  No changes in comparable rows.")
    if unavailable:
        print("  Delta unavailable for: " + ", ".join(sorted(unavailable)))


def compare(before, after, by_owner):
    if before.window_ms != after.window_ms:
        raise ValueError("reports use different spike windows")
    print_quality(before)
    print_quality(after)
    if before.filters != after.filters:
        print("Capture filters differ. Presence and deltas reflect the configured filters.")
    before_assets = {asset for asset, _ in before.api}
    after_assets = {}
    for asset, api in after.api:
        after_assets.setdefault(asset, []).append(api)
    new_assets = after_assets.keys() - before_assets
    comparable = {api for api, status in before.hooks.items() if status == after.hooks.get(api) == "OK"}
    print("\nAssets observed only in the second capture")
    for asset in sorted(new_assets):
        apis = sorted(after_assets[asset])
        coverage = " [API coverage differs]" if any(api not in comparable for api in apis) else ""
        print(f"  {asset} | {', '.join(apis)}{coverage}")
    if not new_assets:
        print("  None.")
    print("\nChanges by asset and API")
    print_changes(before, after, before.api, after.api, comparable)
    if by_owner:
        print("\nChanges by owner path (followed by owner class)")
        print_changes(before, after, before.owners, after.owners, comparable)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("baseline", type=Path)
    parser.add_argument("comparison", type=Path)
    parser.add_argument("--owners", action="store_true", help="include exact owner paths")
    args = parser.parse_args()
    try:
        compare(load(args.baseline), load(args.comparison), args.owners)
    except (OSError, ValueError, csv.Error) as error:
        parser.exit(1, f"AudioProfiler: {error}\n")


if __name__ == "__main__":
    main()
