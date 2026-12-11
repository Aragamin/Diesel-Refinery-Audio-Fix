# Diesel Refinery Audio Fix

A UE4SS mod for **The Last Caretaker** that reduces the diesel refinery's loud intake sound when it draws organic material into the column. The default multiplier is **0.1**, one tenth of the game's original input gain for this sound.

![The Caretaker beside a diesel refinery loaded with organic material](Diesel_Ref_Audio_Fix.png)

## Installation

1. Install a compatible version of UE4SS. The fix was tested on The Last Caretaker `0.11.0.655540` (Steam build `27024100`) with UE4SS `4.0.0` (`30afe5ff`). [UE4SS](https://github.com/UE4SS-RE/RE-UE4SS)
2. With the game closed, extract the `DieselRefineryAudioFix` folder from the ZIP into `Voyage/Binaries/Win64/ue4ss/Mods/` inside the game's installation directory. The mod folder contains `enabled.txt` and `Scripts/main.lua`. [Download the ZIP](https://github.com/Aragamin/Diesel-Refinery-Audio-Fix/releases/latest)
3. Launch the game. To uninstall, close the game and remove the `DieselRefineryAudioFix` folder.

## Volume control

Enter `diesel_refinery_gain 0.1` in the in-game console to set the multiplier for the current session. Enter `diesel_refinery_gain` without a value to check the current setting. The range is `0` (mute) to `1` (original volume). To set a permanent preference, edit `gain` in `DieselRefineryAudioFix/Scripts/config.lua` and restart the game.

## По-русски

Мод для **The Last Caretaker** приглушает звук, который дизельный нефтеперерабатывающий модуль издаёт при подаче органической массы из лотка в колонну. По умолчанию множитель громкости равен **0.1**, одной десятой исходного значения для этого звука.

Для установки нужен UE4SS. При закрытой игре распакуйте папку `DieselRefineryAudioFix` из архива в `Voyage/Binaries/Win64/ue4ss/Mods/` внутри каталога игры. Для удаления закройте игру и уберите папку мода. [Скачать ZIP](https://github.com/Aragamin/Diesel-Refinery-Audio-Fix/releases/latest)

Команда `diesel_refinery_gain 0.1` во внутриигровой консоли задаёт множитель до выхода из игры. Команда без аргумента показывает текущее значение. Диапазон от `0` (отключить звук подачи) до `1` (вернуть исходную громкость). Чтобы сохранить свой уровень для следующих запусков, измените `gain` в `DieselRefineryAudioFix/Scripts/config.lua`.

Результаты экспериментов и инструкции к инструментам диагностики описаны в [DIAGNOSTICS.md](DIAGNOSTICS.md).
