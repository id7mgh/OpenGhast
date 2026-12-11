@echo off
setlocal enabledelayedexpansion

:: =============================================================================
::  OpenGhast
:: =============================================================================

:: 1. Force UTF-8 Code Page for clean Unicode Box Rendering
chcp 65001 >nul 2>&1

:: 2. Force 80 Columns x 30 Lines Display Window
mode con: cols=80 lines=30 >nul 2>&1

:: 3. Storage Paths & Version
set "LOCAL_VER=1.2.1"
set "SCRIPT_PATH=%~f0"
title OpenGhast %LOCAL_VER%

set "APP_DIR=%APPDATA%\OpenGhast"
if exist "%~dp0config.ini" set "APP_DIR=%~dp0"
if "%APP_DIR:~-1%"=="\" set "APP_DIR=%APP_DIR:~0,-1%"
set "CONFIG_FILE=%APP_DIR%\config.ini"
set "BACKUP_DIR=%APP_DIR%\Backups"
set "DISCLAIMER_FILE=%APP_DIR%\.agreed"
set "PRESETS_DIR=%APP_DIR%\Presets"

if not exist "%APP_DIR%" mkdir "%APP_DIR%" >nul 2>&1
if not exist "%BACKUP_DIR%" mkdir "%BACKUP_DIR%" >nul 2>&1
if not exist "%PRESETS_DIR%" mkdir "%PRESETS_DIR%" >nul 2>&1

:: 4. Initialize ANSI Escape Sequences
for /f %%a in ('echo prompt $E^|cmd') do set "ESC=%%a"
set "RED=!ESC![38;5;196m"
set "WHITE=!ESC![38;5;255m"
set "GRAY=!ESC![38;5;244m"
set "GREEN=!ESC![38;5;46m"
set "YELLOW=!ESC![38;5;226m"
set "CYAN=!ESC![38;5;51m"
set "BLUE=!ESC![38;5;39m"
set "MAGENTA=!ESC![38;5;201m"
set "RESET=!ESC![0m"
set "THEME=!RED!"
set "THEME_COLOR=Red"

:: Load Saved Theme Early (so Update & Disclaimer match saved theme)
if exist "%CONFIG_FILE%" (
    for /f "usebackq tokens=1,* delims==" %%A in ("%CONFIG_FILE%") do (
        if /i "%%A"=="THEME_COLOR" set "THEME_COLOR=%%B"
    )
    if defined THEME_COLOR set "THEME_COLOR=!THEME_COLOR: =!"
)
call :APPLY_THEME

:: Internal Test and Silent Startup Arguments
set "ADV_TEST="
set "IS_SILENT_START=0"
if "%~1"=="--startup" (
    set "IS_SILENT_START=1"
)
if "%~1"=="--test-menu" set "ADV_TEST=menu"
if "%~1"=="--test-page1" set "ADV_TEST=1"
if "%~1"=="--test-page2" set "ADV_TEST=2"
if "%~1"=="--test-page3" set "ADV_TEST=3"
if "%~1"=="--test-page4" set "ADV_TEST=4"
if "%~1"=="--test-priority" set "ADV_TEST=priority"
if "%~1"=="--test-disclaimer" (
    set "ADV_TEST=disclaimer"
    goto SHOW_DISCLAIMER
)
if "%~1"=="--test-update" (
    set "ADV_TEST=update"
    set "REMOTE_VER=1.3"
    goto PROMPT_UPDATE
)
if "%~1"=="--test-presets" (
    set "ADV_TEST=presets"
    goto INIT_CONFIG
)

:: Admin Elevation Verification
net session >nul 2>&1
if %errorlevel% neq 0 (
    if "%IS_SILENT_START%"=="1" exit /b 1
    cls
    echo.
    echo     %RED%[!] ADMINISTRATIVE PRIVILEGES REQUIRED%RESET%
    echo     %WHITE%OpenGhast must be run as Administrator to modify network parameters.%RESET%
    echo.
    echo     %GRAY%Right-click OpenGhast.bat and select 'Run as administrator'.%RESET%
    echo.
    pause
    exit /b 1
)

if "%IS_SILENT_START%"=="1" goto INIT_CONFIG
if defined ADV_TEST goto INIT_CONFIG

:: First-Launch Disclaimer Agreement Check
if not exist "%DISCLAIMER_FILE%" goto SHOW_DISCLAIMER

:CHECK_UPDATE
goto INIT_CONFIG
cls
echo.
echo.
echo.
echo.
echo.
call :PRINT_GHAST_FACE
echo                        %GRAY%Checking for OpenGhast updates...%RESET%

set "REMOTE_VER="
set "_CU_TMP=%TEMP%\og_upd_%RANDOM%.tmp"
if exist "%_CU_TMP%" del "%_CU_TMP%" >nul 2>&1
:: 1. Primary check: Fetch version from files/updator on GitHub repo
curl.exe -s -L --connect-timeout 1 --max-time 2 "https://raw.githubusercontent.com/id7mgh/OpenGhast/main/files/updator" -o "%_CU_TMP%" >nul 2>&1
set "_CU_RC=!errorlevel!"
if "!_CU_RC!"=="0" if exist "%_CU_TMP%" (
    for /f "usebackq tokens=1 delims= " %%V in ("%_CU_TMP%") do (
        if not defined REMOTE_VER set "REMOTE_VER=%%~V"
    )
)
if exist "%_CU_TMP%" del "%_CU_TMP%" >nul 2>&1

:: 2. Fallback check: GitHub Releases API only if primary endpoint connected but returned invalid content
if defined REMOTE_VER (
    set "REMOTE_VER=!REMOTE_VER:"=!"
    set "REMOTE_VER=!REMOTE_VER:v=!"
    set "REMOTE_VER=!REMOTE_VER:V=!"
    set "REMOTE_VER=!REMOTE_VER: =!"
)
call :VALIDATE_VERSION "!REMOTE_VER!" IS_VALID_VER
if "!IS_VALID_VER!"=="0" set "REMOTE_VER="

if not defined REMOTE_VER if "!_CU_RC!"=="0" (
    for /f "usebackq tokens=2 delims=:, " %%A in (`curl.exe -s -L --connect-timeout 1 --max-time 2 "https://api.github.com/repos/id7mgh/OpenGhast/releases/latest" 2^>nul ^| findstr /i "\"tag_name\""`) do (
        if not defined REMOTE_VER set "REMOTE_VER=%%~A"
    )
    if defined REMOTE_VER (
        set "REMOTE_VER=!REMOTE_VER:"=!"
        set "REMOTE_VER=!REMOTE_VER:v=!"
        set "REMOTE_VER=!REMOTE_VER:V=!"
        set "REMOTE_VER=!REMOTE_VER: =!"
        call :VALIDATE_VERSION "!REMOTE_VER!" IS_VALID_VER
        if "!IS_VALID_VER!"=="0" set "REMOTE_VER="
    )
)

if not defined REMOTE_VER goto INIT_CONFIG
if "%REMOTE_VER%"=="%LOCAL_VER%" goto INIT_CONFIG

:: Semantic Version Comparison (Major.Minor.Patch)
set "LOC_MAJ=0"
set "LOC_MIN=0"
set "LOC_PAT=0"
set "REM_MAJ=0"
set "REM_MIN=0"
set "REM_PAT=0"
for /f "tokens=1-3 delims=." %%A in ("%LOCAL_VER%") do (
    if not "%%A"=="" call :PARSE_INT "%%A" 0 9999 LOC_MAJ
    if not "%%B"=="" call :PARSE_INT "%%B" 0 9999 LOC_MIN
    if not "%%C"=="" call :PARSE_INT "%%C" 0 9999 LOC_PAT
)
for /f "tokens=1-3 delims=." %%A in ("!REMOTE_VER!") do (
    if not "%%A"=="" call :PARSE_INT "%%A" 0 9999 REM_MAJ
    if not "%%B"=="" call :PARSE_INT "%%B" 0 9999 REM_MIN
    if not "%%C"=="" call :PARSE_INT "%%C" 0 9999 REM_PAT
)
if not defined LOC_MAJ set "LOC_MAJ=0"
if not defined LOC_MIN set "LOC_MIN=0"
if not defined LOC_PAT set "LOC_PAT=0"
if not defined REM_MAJ set "REM_MAJ=0"
if not defined REM_MIN set "REM_MIN=0"
if not defined REM_PAT set "REM_PAT=0"

set "IS_NEWER=0"
if !REM_MAJ! GTR !LOC_MAJ! set "IS_NEWER=1"
if !REM_MAJ! EQU !LOC_MAJ! if !REM_MIN! GTR !LOC_MIN! set "IS_NEWER=1"
if !REM_MAJ! EQU !LOC_MAJ! if !REM_MIN! EQU !LOC_MIN! if !REM_PAT! GTR !LOC_PAT! set "IS_NEWER=1"

if "!IS_NEWER!"=="0" goto INIT_CONFIG

:PROMPT_UPDATE
cls
call :PRINT_HEADER
call :CALC_PAD UP_SPACES "  UPDATE AVAILABLE: !LOCAL_VER!  --> !REMOTE_VER!" 68

echo     %THEME%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %WHITE%UPDATE AVAILABLE: %THEME%%LOCAL_VER%  ──^> %GREEN%%REMOTE_VER%!UP_SPACES!%THEME%│%RESET%
echo     %THEME%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %WHITE%A newer version of OpenGhast is ready to install from GitHub.     %THEME%│%RESET%
echo     %THEME%│  %WHITE%Would you like to download and install this update now?           %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %THEME%[%WHITE%Y%THEME%] %WHITE%Download ^& Update Now             %THEME%[%WHITE%N%THEME%] %WHITE%Skip and Continue       %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
if "%ADV_TEST%"=="update" exit /b 0
set "USER_UPDATE_CHOICE="
set /p "USER_UPDATE_CHOICE=    %THEME%> %WHITE%Select [Y/N]: %RESET%"
if defined USER_UPDATE_CHOICE set "USER_UPDATE_CHOICE=!USER_UPDATE_CHOICE: =!"
if /i "%USER_UPDATE_CHOICE%"=="N" goto INIT_CONFIG
if /i not "%USER_UPDATE_CHOICE%"=="Y" goto PROMPT_UPDATE

cls
call :PRINT_HEADER
echo     %THEME%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %THEME%│  %WHITE%DOWNLOADING OPENGHAST UPDATE...                                   %THEME%│%RESET%
echo     %THEME%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
set "NEW_BAT=%TEMP%\OpenGhast_New.bat"
if exist "%NEW_BAT%" del "%NEW_BAT%" >nul 2>&1

curl.exe -s -L --max-time 15 "https://github.com/id7mgh/OpenGhast/releases/latest/download/OpenGhast.bat" -o "%NEW_BAT%"
set "DL_OK=0"
if exist "%NEW_BAT%" (
    for %%F in ("%NEW_BAT%") do (
        if %%~zF GTR 1000 (
            findstr /i /c:"@echo off" "%NEW_BAT%" >nul 2>&1 && set "DL_OK=1"
        )
    )
)
if "!DL_OK!"=="0" (
    if exist "%NEW_BAT%" del "%NEW_BAT%" >nul 2>&1
    curl.exe -s -L --max-time 15 "https://raw.githubusercontent.com/id7mgh/OpenGhast/main/OpenGhast.bat" -o "%NEW_BAT%"
    if exist "%NEW_BAT%" (
        for %%F in ("%NEW_BAT%") do (
            if %%~zF GTR 1000 (
                findstr /i /c:"@echo off" "%NEW_BAT%" >nul 2>&1 && set "DL_OK=1"
            )
        )
    )
)

if "!DL_OK!"=="1" (
    echo.
    echo     %GREEN%Update downloaded successfully. Restarting...%RESET%
    timeout /t 1 >nul
    (
        echo @echo off
        echo timeout /t 2 ^>nul
        echo copy /y "%NEW_BAT%" "%SCRIPT_PATH%" ^>nul
        echo del "%NEW_BAT%" ^>nul 2^>^&1
        echo start "" "%SCRIPT_PATH%"
        echo ^(goto^) 2^>nul ^& del "%%~f0"
    ) > "%TEMP%\og_updater.bat"
    start "" "%TEMP%\og_updater.bat"
    exit /b 0
)
if exist "%NEW_BAT%" del "%NEW_BAT%" >nul 2>&1
echo.
echo     %RED%Update download failed. Continuing with current version...%RESET%
timeout /t 2 >nul
goto INIT_CONFIG

:INIT_CONFIG
if not exist "%CONFIG_FILE%" (
    (
        echo CONFIG_VER=1.2
        echo PRESETS_VER=2
        echo SMART_PACKETS=1
        echo LATENCY=1
        echo RESPONSIVENESS=100
        echo TUNING=normal
        echo CONN_TYPE=Fiber
        echo STABLE=1
        echo COMPETITIVE=1
        echo STATUS=STOPPED
        echo MTU_AUTO=1
        echo MTU_VAL=1500
        echo PACKET_DELAY=0
        echo NET_PRIORITY=0
        echo CONGESTION=CUBIC
        echo GHAST_PRIORITY=1
        echo POWER_SAVING=0
        echo STARTUP_APPLY=1
        echo SYSTEM_TWEAKS=1
        echo NIC_TWEAKS_START=1
        echo QOS_ENGINE_START=1
        echo THEME_COLOR=Red
    ) > "%CONFIG_FILE%"
)

call :LOAD_CONFIG_FILE

:: Migrate older 1.1 configs cleanly once
if not "%CONFIG_VER%"=="1.2" (
    if "%RESPONSIVENESS%"=="0" set "RESPONSIVENESS=100"
    if "%NET_PRIORITY%"=="63" set "NET_PRIORITY=0"
    if defined PACKET_DELAY (
        call :PARSE_INT "!PACKET_DELAY!" 0 100 _TMP_PD
        if defined _TMP_PD if !_TMP_PD! GTR 6 set "PACKET_DELAY=6"
    )
    set "CONFIG_VER=1.2"
    call :SAVE_STATE
)

call :NORMALIZE_CONFIG

set "RESTART_NOTE=0"
call :APPLY_THEME

:: Sync Windows Startup entry if enabled (elevated Scheduled Task)
if not defined ADV_TEST (
    if "%IS_SILENT_START%"=="0" (
        call :SYNC_STARTUP_SILENT
    )
)

call :INIT_DEFAULT_PRESETS

if "%IS_SILENT_START%"=="1" (
    if "%STARTUP_APPLY%"=="1" (
        call :START_OPTIMIZER_CORE >nul 2>&1
        set "STATUS=RUNNING"
        call :SAVE_STATE
    )
    exit /b 0
)

if "%ADV_TEST%"=="menu" goto MAIN_MENU
if "%ADV_TEST%"=="1" goto MENU_ADV
if "%ADV_TEST%"=="2" goto MENU_ADV_P2
if "%ADV_TEST%"=="3" goto MENU_ADV_P3
if "%ADV_TEST%"=="4" goto MENU_ADV_P4
if "%ADV_TEST%"=="priority" goto MENU_ADV_PRIORITY
if "%ADV_TEST%"=="presets" goto MENU_PRESETS

:MAIN_MENU
call :UPDATE_DISP_VARS main
cls
call :PRINT_HEADER
echo     %THEME%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %THEME%[%WHITE%1%THEME%] %WHITE%Smart Packets        : %THEME%[%WHITE%!SP_DISP!%THEME%]!SP_SPACES!%THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%2%THEME%] %WHITE%Latency              : %THEME%[%WHITE%!LATENCY!%THEME%]!LAT_SPACES!%THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%3%THEME%] %WHITE%Responsiveness       : %THEME%[%WHITE%!RESPONSIVENESS!%%%THEME%]!RESP_SPACES!%THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%4%THEME%] %WHITE%TCP Auto-Tuning      : %THEME%[%WHITE%!TUNING_DISP!%THEME%]!TUNE_SPACES!%THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%5%THEME%] %WHITE%Connection Type      : %THEME%[%WHITE%!CONN_TYPE!%THEME%]!CONN_SPACES!%THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%6%THEME%] %WHITE%Stability Mode       : %THEME%[%WHITE%!STAB_DISP!%THEME%]!STAB_SPACES!%THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%7%THEME%] %WHITE%Competitive Mode     : %THEME%[%WHITE%!COMP_DISP!%THEME%]!COMP_SPACES!%THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%8%THEME%] %WHITE%Advanced Settings                                             %THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%9%THEME%] %WHITE%Presets                                                       %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %THEME%│                                                                    │%RESET%
if "%STATUS%"=="RUNNING" goto _MM_SRV_RUN
echo     %THEME%│  %THEME%[%WHITE%S%THEME%] %WHITE%Start Services       : %THEME%[%WHITE%Stopped%THEME%]!SRV_SPACES!%THEME%│%RESET%
goto _MM_SRV_DONE
:_MM_SRV_RUN
if "%RESTART_NOTE%"=="1" (
    echo     %THEME%│  %THEME%[%WHITE%S%THEME%] %WHITE%Stop Services        : %THEME%[%WHITE%Running%THEME%] %YELLOW%^(Restart to apply changes^)%RESET%!SRV_SPACES!%THEME%│%RESET%
) else (
    echo     %THEME%│  %THEME%[%WHITE%S%THEME%] %WHITE%Stop Services        : %THEME%[%WHITE%Running%THEME%]!SRV_SPACES!%THEME%│%RESET%
)
:_MM_SRV_DONE
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
if "%ADV_TEST%"=="menu" exit /b 0
set "CHOICE="
if "%STATUS%"=="RUNNING" if "%RESTART_NOTE%"=="1" (
    set /p "CHOICE=    %THEME%> %WHITE%Select an option ([R] Restart): %RESET%"
    goto _MM_GOT_CHOICE
)
set /p "CHOICE=    %THEME%> %WHITE%Select an option: %RESET%"
:_MM_GOT_CHOICE
if defined CHOICE set "CHOICE=!CHOICE: =!"

if "%CHOICE%"=="1" goto TOGGLE_SMART_PACKETS
if "%CHOICE%"=="2" goto MENU_LATENCY
if "%CHOICE%"=="3" goto MENU_RESPONSIVENESS
if "%CHOICE%"=="4" goto MENU_TUNING
if "%CHOICE%"=="5" goto MENU_CONN_TYPE
if "%CHOICE%"=="6" goto TOGGLE_STABILITY
if "%CHOICE%"=="7" goto TOGGLE_COMPETITIVE
if "%CHOICE%"=="8" goto MENU_ADV
if "%CHOICE%"=="9" goto MENU_PRESETS
if /i "%CHOICE%"=="P" goto MENU_PRESETS
if /i "%CHOICE%"=="R" (
    if "!STATUS!"=="RUNNING" (
        goto RESTART_OPTIMIZER
    )
)
if /i "%CHOICE%"=="S" (
    if "!STATUS!"=="RUNNING" (
        goto STOP_OPTIMIZER
    ) else (
        goto START_OPTIMIZER
    )
)
if /i "%CHOICE%"=="Q" exit /b 0
if /i "%CHOICE%"=="X" exit /b 0
goto MAIN_MENU

:: -----------------------------------------------------------------------------
:: CONFIG LOAD / NORMALIZE / PADDING HELPERS
:: -----------------------------------------------------------------------------
:LOAD_CONFIG_FILE
if not exist "%CONFIG_FILE%" exit /b
for /f "usebackq tokens=1,* delims==" %%A in ("%CONFIG_FILE%") do (
    set "_K=%%A"
    if defined _K (
        set "_K=!_K: =!"
        if /i "!_K!"=="CONFIG_VER" set "CONFIG_VER=%%B"
        if /i "!_K!"=="PRESETS_VER" set "PRESETS_VER=%%B"
        if /i "!_K!"=="SMART_PACKETS" set "SMART_PACKETS=%%B"
        if /i "!_K!"=="LATENCY" set "LATENCY=%%B"
        if /i "!_K!"=="RESPONSIVENESS" set "RESPONSIVENESS=%%B"
        if /i "!_K!"=="TUNING" set "TUNING=%%B"
        if /i "!_K!"=="CONN_TYPE" set "CONN_TYPE=%%B"
        if /i "!_K!"=="STABLE" set "STABLE=%%B"
        if /i "!_K!"=="COMPETITIVE" set "COMPETITIVE=%%B"
        if /i "!_K!"=="STATUS" set "STATUS=%%B"
        if /i "!_K!"=="MTU_AUTO" set "MTU_AUTO=%%B"
        if /i "!_K!"=="MTU_VAL" set "MTU_VAL=%%B"
        if /i "!_K!"=="PACKET_DELAY" set "PACKET_DELAY=%%B"
        if /i "!_K!"=="NET_PRIORITY" set "NET_PRIORITY=%%B"
        if /i "!_K!"=="CONGESTION" set "CONGESTION=%%B"
        if /i "!_K!"=="GHAST_PRIORITY" set "GHAST_PRIORITY=%%B"
        if /i "!_K!"=="POWER_SAVING" set "POWER_SAVING=%%B"
        if /i "!_K!"=="STARTUP_APPLY" set "STARTUP_APPLY=%%B"
        if /i "!_K!"=="SYSTEM_TWEAKS" set "SYSTEM_TWEAKS=%%B"
        if /i "!_K!"=="NIC_TWEAKS_START" set "NIC_TWEAKS_START=%%B"
        if /i "!_K!"=="QOS_ENGINE_START" set "QOS_ENGINE_START=%%B"
        if /i "!_K!"=="THEME_COLOR" set "THEME_COLOR=%%B"
    )
)
exit /b

:LOAD_PRESET_INI
:: Loads only the 14 preset keys (preserves STATUS, THEME_COLOR, startup toggles)
if not exist "%~1" exit /b 1
for /f "usebackq tokens=1,* delims==" %%A in ("%~1") do (
    set "_K=%%A"
    if defined _K (
        set "_K=!_K: =!"
        if /i "!_K!"=="SMART_PACKETS" set "SMART_PACKETS=%%B"
        if /i "!_K!"=="LATENCY" set "LATENCY=%%B"
        if /i "!_K!"=="RESPONSIVENESS" set "RESPONSIVENESS=%%B"
        if /i "!_K!"=="TUNING" set "TUNING=%%B"
        if /i "!_K!"=="CONN_TYPE" set "CONN_TYPE=%%B"
        if /i "!_K!"=="STABLE" set "STABLE=%%B"
        if /i "!_K!"=="COMPETITIVE" set "COMPETITIVE=%%B"
        if /i "!_K!"=="MTU_AUTO" set "MTU_AUTO=%%B"
        if /i "!_K!"=="MTU_VAL" set "MTU_VAL=%%B"
        if /i "!_K!"=="PACKET_DELAY" set "PACKET_DELAY=%%B"
        if /i "!_K!"=="NET_PRIORITY" set "NET_PRIORITY=%%B"
        if /i "!_K!"=="CONGESTION" set "CONGESTION=%%B"
        if /i "!_K!"=="GHAST_PRIORITY" set "GHAST_PRIORITY=%%B"
        if /i "!_K!"=="POWER_SAVING" set "POWER_SAVING=%%B"
    )
)
exit /b 0

:NORMALIZE_CONFIG
if not "%SMART_PACKETS%"=="0" set "SMART_PACKETS=1"

call :PARSE_INT "!LATENCY!" 1 255 _VALID_NUM
if defined _VALID_NUM (set "LATENCY=!_VALID_NUM!") else (set "LATENCY=1")

call :PARSE_INT "!RESPONSIVENESS!" 1 100 _VALID_NUM
if defined _VALID_NUM (set "RESPONSIVENESS=!_VALID_NUM!") else (set "RESPONSIVENESS=100")

set "_TUNE_OK=0"
for %%T in (normal restricted highlyrestricted disabled experimental) do (
    if /i "!TUNING!"=="%%T" (
        set "TUNING=%%T"
        set "_TUNE_OK=1"
    )
)
if "!_TUNE_OK!"=="0" set "TUNING=normal"

if /i "!CONN_TYPE!"=="VDSL" (set "CONN_TYPE=VDSL") else if /i "!CONN_TYPE!"=="ADSL" (set "CONN_TYPE=ADSL") else (set "CONN_TYPE=Fiber")
if not "%STABLE%"=="0" set "STABLE=1"
if not "%COMPETITIVE%"=="0" set "COMPETITIVE=1"
if /i "%STATUS%"=="RUNNING" (set "STATUS=RUNNING") else (set "STATUS=STOPPED")
if not "%MTU_AUTO%"=="0" set "MTU_AUTO=1"

call :PARSE_INT "!MTU_VAL!" 576 1500 _VALID_NUM
if defined _VALID_NUM (set "MTU_VAL=!_VALID_NUM!") else (set "MTU_VAL=1500")

call :PARSE_INT "!PACKET_DELAY!" 0 6 _VALID_NUM
if defined _VALID_NUM (set "PACKET_DELAY=!_VALID_NUM!") else (set "PACKET_DELAY=0")

call :PARSE_INT "!NET_PRIORITY!" 0 100 _VALID_NUM
if defined _VALID_NUM (set "NET_PRIORITY=!_VALID_NUM!") else (set "NET_PRIORITY=0")

if /i "!CONGESTION!"=="Default" (
    set "CONGESTION=Default"
) else if /i "!CONGESTION!"=="NewReno" (
    set "CONGESTION=NewReno"
) else if /i "!CONGESTION!"=="BBR2" (
    set "CONGESTION=BBR2"
) else if /i "!CONGESTION!"=="CTCP" (
    set "CONGESTION=CTCP"
) else (
    set "CONGESTION=CUBIC"
)

if not "%GHAST_PRIORITY%"=="0" set "GHAST_PRIORITY=1"
if not "%POWER_SAVING%"=="1" set "POWER_SAVING=0"
if not "%STARTUP_APPLY%"=="0" set "STARTUP_APPLY=1"
if not "%SYSTEM_TWEAKS%"=="0" set "SYSTEM_TWEAKS=1"
if not "%NIC_TWEAKS_START%"=="0" set "NIC_TWEAKS_START=1"
if not "%QOS_ENGINE_START%"=="0" set "QOS_ENGINE_START=1"
if not defined CONFIG_VER set "CONFIG_VER=1.2"
if not defined PRESETS_VER set "PRESETS_VER=2"
exit /b

:PARSE_INT
:: Args: %1=rawValue %2=min %3=max %4=outVar
set "%~4="
set "_pi_raw=%~1"
if not defined _pi_raw exit /b
set "_pi_raw=!_pi_raw: =!"
if not defined _pi_raw exit /b
for /f "delims=0123456789" %%A in ("!_pi_raw!") do exit /b
:: Strip leading zeros in O(1) to avoid cmd octal traps (08/09)
set "_pi_z="
for /f "tokens=* delims=0" %%Z in ("!_pi_raw!") do set "_pi_z=%%Z"
if defined _pi_z (set "_pi_raw=!_pi_z!") else (set "_pi_raw=0")
if not "!_pi_raw:~7,1!"=="" exit /b
if !_pi_raw! GEQ %~2 if !_pi_raw! LEQ %~3 set "%~4=!_pi_raw!"
exit /b

:VALIDATE_VERSION
:: Args: %1=verStr %2=outBoolVar
set "%~2=0"
set "_vv_s=%~1"
if not defined _vv_s exit /b
if not "!_vv_s:~15!"=="" exit /b
if not "!_vv_s:..=!"=="!_vv_s!" exit /b
for /f "delims=0123456789." %%A in ("!_vv_s!") do exit /b
if "!_vv_s:~0,1!"=="." exit /b
if "!_vv_s:~-1!"=="." exit /b
set "_vv_a="
set "_vv_b="
set "_vv_c="
set "_vv_d="
for /f "tokens=1-4 delims=." %%A in ("!_vv_s!") do (
    set "_vv_a=%%A"
    set "_vv_b=%%B"
    set "_vv_c=%%C"
    set "_vv_d=%%D"
)
if defined _vv_d exit /b
call :PARSE_INT "!_vv_a!" 0 9999 _vv_chk
if not defined _vv_chk exit /b
if not defined _vv_b exit /b
call :PARSE_INT "!_vv_b!" 0 9999 _vv_chk
if not defined _vv_chk exit /b
if defined _vv_c (
    call :PARSE_INT "!_vv_c!" 0 9999 _vv_chk
    if not defined _vv_chk exit /b
)
set "%~2=1"
exit /b

:CALC_PAD
:: Args: %1=outVar %2=visibleAsciiText %3=targetWidth (O(1) binary length slicing, zero loops)
set "_cp_txt=%~2"
set "_cp_pad=                                                                    "
if not "%~3"=="68" (
    set "_cp_pad="
    for /l %%i in (1,1,%~3) do set "_cp_pad=!_cp_pad! "
)
if not defined _cp_txt goto _CP_DONE
if not "!_cp_txt:~64!"=="" (set "_cp_txt=!_cp_txt:~64!" & set "_cp_pad=!_cp_pad:~64!")
if not "!_cp_txt:~32!"=="" (set "_cp_txt=!_cp_txt:~32!" & set "_cp_pad=!_cp_pad:~32!")
if not "!_cp_txt:~16!"=="" (set "_cp_txt=!_cp_txt:~16!" & set "_cp_pad=!_cp_pad:~16!")
if not "!_cp_txt:~8!"==""  (set "_cp_txt=!_cp_txt:~8!"  & set "_cp_pad=!_cp_pad:~8!")
if not "!_cp_txt:~4!"==""  (set "_cp_txt=!_cp_txt:~4!"  & set "_cp_pad=!_cp_pad:~4!")
if not "!_cp_txt:~2!"==""  (set "_cp_txt=!_cp_txt:~2!"  & set "_cp_pad=!_cp_pad:~2!")
if not "!_cp_txt:~1!"==""  (set "_cp_txt=!_cp_txt:~1!"  & set "_cp_pad=!_cp_pad:~1!")
if defined _cp_txt if defined _cp_pad set "_cp_pad=!_cp_pad:~1!"
:_CP_DONE
set "%~1=!_cp_pad!"
exit /b

:UPDATE_DISP_VARS
set "_udv_scope=%~1"
if /i "%_udv_scope%"=="main" goto _UDV_MAIN
if /i "%_udv_scope%"=="p1" goto _UDV_P1
if /i "%_udv_scope%"=="p3" goto _UDV_P3
if /i "%_udv_scope%"=="p4" goto _UDV_P4

:_UDV_MAIN
set "SP_DISP=ENABLED"
if "%SMART_PACKETS%"=="0" set "SP_DISP=DISABLED"
call :CALC_PAD SP_SPACES "  [1] Smart Packets        : [!SP_DISP!]" 68

call :CALC_PAD LAT_SPACES "  [2] Latency              : [!LATENCY!]" 68

call :CALC_PAD RESP_SPACES "  [3] Responsiveness       : [!RESPONSIVENESS!P]" 68

set "TUNING_DISP=Normal"
if "%TUNING%"=="restricted" set "TUNING_DISP=Restricted"
if "%TUNING%"=="highlyrestricted" set "TUNING_DISP=Highly Restricted"
if "%TUNING%"=="disabled" set "TUNING_DISP=Disabled"
if "%TUNING%"=="experimental" set "TUNING_DISP=Experimental"
call :CALC_PAD TUNE_SPACES "  [4] TCP Auto-Tuning      : [!TUNING_DISP!]" 68

call :CALC_PAD CONN_SPACES "  [5] Connection Type      : [!CONN_TYPE!]" 68

set "STAB_DISP=ENABLED"
if "%STABLE%"=="0" set "STAB_DISP=DISABLED"
call :CALC_PAD STAB_SPACES "  [6] Stability Mode       : [!STAB_DISP!]" 68

set "COMP_DISP=ENABLED"
if "%COMPETITIVE%"=="0" set "COMP_DISP=DISABLED"
call :CALC_PAD COMP_SPACES "  [7] Competitive Mode     : [!COMP_DISP!]" 68

if "%STATUS%"=="RUNNING" (
    if "%RESTART_NOTE%"=="1" (
        call :CALC_PAD SRV_SPACES "  [S] Stop Services        : [Running] (Restart to apply changes)" 68
    ) else (
        call :CALC_PAD SRV_SPACES "  [S] Stop Services        : [Running]" 68
    )
) else (
    call :CALC_PAD SRV_SPACES "  [S] Start Services       : [Stopped]" 68
)
if /i "%_udv_scope%"=="main" exit /b

:: Advanced Page 1
:_UDV_P1
set "MTU_DISP=Auto (!MTU_VAL!)"
if "%MTU_AUTO%"=="0" set "MTU_DISP=Manual !MTU_VAL!"
call :CALC_PAD MTU_SPACES "  [1] MTU Size                 : [!MTU_DISP!]" 68

call :CALC_PAD PD_SPACES "  [2] Packets Delay            : [!PACKET_DELAY!]" 68

call :CALC_PAD NP_SPACES "  [3] Network Priority         : [!NET_PRIORITY!]" 68

set "CONG_DISP=!CONGESTION!"
call :CALC_PAD CONG_SPACES "  [4] Congestion Provider      : [!CONG_DISP!]" 68

set "GHAST_PRIO_DISP=ENABLED"
if "%GHAST_PRIORITY%"=="0" set "GHAST_PRIO_DISP=DISABLED"
call :CALC_PAD GPRIO_SPACES "  [5] Ghast Priority Mode      : [!GHAST_PRIO_DISP!]" 68

set "POW_SAVE_DISP=DISABLED"
if "%POWER_SAVING%"=="1" set "POW_SAVE_DISP=ENABLED"
call :CALC_PAD PSAVE_SPACES "  [6] Power Saving Features    : [!POW_SAVE_DISP!]" 68
if /i "%_udv_scope%"=="p1" exit /b

:: Advanced Page 3
:_UDV_P3
set "STARTUP_DISP=DISABLED"
if "%STARTUP_APPLY%"=="1" set "STARTUP_DISP=ENABLED"
call :CALC_PAD STARTUP_SPACES "  [1] Apply on Windows Startup : [!STARTUP_DISP!]" 68

set "SYS_TWEAKS_DISP=ENABLED"
if "%SYSTEM_TWEAKS%"=="0" set "SYS_TWEAKS_DISP=DISABLED"
call :CALC_PAD SYS_TWEAKS_SPACES "  [2] System TCP/IP Tweaks     : [!SYS_TWEAKS_DISP!]" 68

set "NIC_START_DISP=ENABLED"
if "%NIC_TWEAKS_START%"=="0" set "NIC_START_DISP=DISABLED"
call :CALC_PAD NIC_START_SPACES "  [3] Hardware NIC Tweaks      : [!NIC_START_DISP!]" 68

set "QOS_START_DISP=ENABLED"
if "%QOS_ENGINE_START%"=="0" set "QOS_START_DISP=DISABLED"
call :CALC_PAD QOS_START_SPACES "  [4] Minecraft QoS Engine     : [!QOS_START_DISP!]" 68
if /i "%_udv_scope%"=="p3" exit /b

:: Advanced Page 4
:_UDV_P4
call :CALC_PAD THEME_PAD "  [1] Theme Color           : [!THEME_COLOR!]" 68
exit /b

:: -----------------------------------------------------------------------------
:: NOTIFY RESTART NEEDED (Sets restart note if running)
:: -----------------------------------------------------------------------------
:NOTIFY_RESTART_NEEDED
if "%STATUS%"=="RUNNING" (
    set "RESTART_NOTE=1"
)
exit /b

:: -----------------------------------------------------------------------------
:: SETTING 1: SMART PACKETS TOGGLE
:: -----------------------------------------------------------------------------
:TOGGLE_SMART_PACKETS
call :NOTIFY_RESTART_NEEDED
if "%SMART_PACKETS%"=="1" (
    set "SMART_PACKETS=0"
) else (
    set "SMART_PACKETS=1"
)
call :SAVE_STATE
goto MAIN_MENU

:: -----------------------------------------------------------------------------
:: SETTING 2: LATENCY DIRECT INPUT (1-255)
:: -----------------------------------------------------------------------------
:MENU_LATENCY
cls
call :PRINT_HEADER
call :CALC_PAD LAT_PAD "  Current Value : [!LATENCY!]" 68
echo     %THEME%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %WHITE%LATENCY                                                           %THEME%│%RESET%
echo     %THEME%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %WHITE%Current Value : %THEME%[%WHITE%!LATENCY!%THEME%]%WHITE%!LAT_PAD!%THEME%│%RESET%
echo     %THEME%│  %WHITE%Allowed Range : 1 - 255 (1 = Lowest / 255 = Highest)              %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %THEME%[%WHITE%B%THEME%] %WHITE%Back to Main Menu                                             %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
set "NEW_LAT="
set /p "NEW_LAT=    %THEME%> %WHITE%Enter Latency value (1-255): %RESET%"
if defined NEW_LAT set "NEW_LAT=!NEW_LAT: =!"
if /i "!NEW_LAT!"=="B" goto MAIN_MENU
call :PARSE_INT "!NEW_LAT!" 1 255 VALID_LAT
if defined VALID_LAT (
    call :NOTIFY_RESTART_NEEDED
    set "LATENCY=!VALID_LAT!"
    call :SAVE_STATE
    goto MAIN_MENU
)
echo.
echo     %RED%[!] Invalid value. Please enter a number between 1 and 255.%RESET%
timeout /t 2 >nul
goto MENU_LATENCY

:: -----------------------------------------------------------------------------
:: SETTING 3: RESPONSIVENESS DIRECT INPUT (1-100, 100=No Limit)
:: -----------------------------------------------------------------------------
:MENU_RESPONSIVENESS
cls
call :PRINT_HEADER
call :CALC_PAD RESP_PAD "  Current Value : [!RESPONSIVENESS!%%]" 68
echo     %THEME%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %WHITE%RESPONSIVENESS                                                    %THEME%│%RESET%
echo     %THEME%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %WHITE%Current Value : %THEME%[%WHITE%!RESPONSIVENESS!%%%THEME%]%WHITE%!RESP_PAD!%THEME%│%RESET%
echo     %THEME%│  %WHITE%Allowed Range : 1 - 100 (100 = No Limit / 1-99 = Cap %%)           %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %THEME%[%WHITE%B%THEME%] %WHITE%Back to Main Menu                                             %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
set "NEW_RESP="
set /p "NEW_RESP=    %THEME%> %WHITE%Enter Responsiveness value (1-100): %RESET%"
if defined NEW_RESP set "NEW_RESP=!NEW_RESP: =!"
if /i "!NEW_RESP!"=="B" goto MAIN_MENU
call :PARSE_INT "!NEW_RESP!" 1 100 VALID_RESP
if defined VALID_RESP (
    call :NOTIFY_RESTART_NEEDED
    set "RESPONSIVENESS=!VALID_RESP!"
    call :SAVE_STATE
    goto MAIN_MENU
)
echo.
echo     %RED%[!] Invalid value. Please enter a number between 1 and 100.%RESET%
timeout /t 2 >nul
goto MENU_RESPONSIVENESS

:: -----------------------------------------------------------------------------
:: SETTING 4: TCP AUTO-TUNING SUB-MENU
:: -----------------------------------------------------------------------------
:MENU_TUNING
cls
call :PRINT_HEADER
echo     %THEME%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %WHITE%TCP AUTO-TUNING SELECTION                                         %THEME%│%RESET%
echo     %THEME%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %THEME%[%WHITE%1%THEME%] %WHITE%Normal (Default)                                              %THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%2%THEME%] %WHITE%Restricted                                                    %THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%3%THEME%] %WHITE%Highly Restricted                                             %THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%4%THEME%] %WHITE%Disabled                                                      %THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%5%THEME%] %WHITE%Experimental                                                  %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %THEME%[%WHITE%B%THEME%] %WHITE%Back to Main Menu                                             %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
set "T_CHOICE="
set /p "T_CHOICE=    %THEME%> %WHITE%Select Auto-Tuning Level: %RESET%"
if defined T_CHOICE set "T_CHOICE=!T_CHOICE: =!"

if "%T_CHOICE%"=="1" (
    call :NOTIFY_RESTART_NEEDED
    set "TUNING=normal"
    call :SAVE_STATE
    goto MAIN_MENU
)
if "%T_CHOICE%"=="2" (
    call :NOTIFY_RESTART_NEEDED
    set "TUNING=restricted"
    call :SAVE_STATE
    goto MAIN_MENU
)
if "%T_CHOICE%"=="3" (
    call :NOTIFY_RESTART_NEEDED
    set "TUNING=highlyrestricted"
    call :SAVE_STATE
    goto MAIN_MENU
)
if "%T_CHOICE%"=="4" (
    call :NOTIFY_RESTART_NEEDED
    set "TUNING=disabled"
    call :SAVE_STATE
    goto MAIN_MENU
)
if "%T_CHOICE%"=="5" (
    call :NOTIFY_RESTART_NEEDED
    set "TUNING=experimental"
    call :SAVE_STATE
    goto MAIN_MENU
)
if /i "%T_CHOICE%"=="B" goto MAIN_MENU
goto MENU_TUNING

:: -----------------------------------------------------------------------------
:: SETTING 5: CONNECTION TYPE SUB-MENU
:: -----------------------------------------------------------------------------
:MENU_CONN_TYPE
cls
call :PRINT_HEADER
echo     %THEME%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %WHITE%CONNECTION TYPE SELECTION                                         %THEME%│%RESET%
echo     %THEME%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %THEME%[%WHITE%1%THEME%] %WHITE%Fiber                                                         %THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%2%THEME%] %WHITE%VDSL                                                          %THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%3%THEME%] %WHITE%ADSL                                                          %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %THEME%[%WHITE%B%THEME%] %WHITE%Back to Main Menu                                             %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
set "C_CHOICE="
set /p "C_CHOICE=    %THEME%> %WHITE%Select Connection Type: %RESET%"
if defined C_CHOICE set "C_CHOICE=!C_CHOICE: =!"

if "%C_CHOICE%"=="1" (
    call :NOTIFY_RESTART_NEEDED
    set "CONN_TYPE=Fiber"
    call :SAVE_STATE
    goto MAIN_MENU
)
if "%C_CHOICE%"=="2" (
    call :NOTIFY_RESTART_NEEDED
    set "CONN_TYPE=VDSL"
    call :SAVE_STATE
    goto MAIN_MENU
)
if "%C_CHOICE%"=="3" (
    call :NOTIFY_RESTART_NEEDED
    set "CONN_TYPE=ADSL"
    call :SAVE_STATE
    goto MAIN_MENU
)
if /i "%C_CHOICE%"=="B" goto MAIN_MENU
goto MENU_CONN_TYPE

:: -----------------------------------------------------------------------------
:: SETTING 6: STABILITY MODE TOGGLE
:: -----------------------------------------------------------------------------
:TOGGLE_STABILITY
call :NOTIFY_RESTART_NEEDED
if "%STABLE%"=="1" (
    set "STABLE=0"
) else (
    set "STABLE=1"
)
call :SAVE_STATE
goto MAIN_MENU

:: -----------------------------------------------------------------------------
:: SETTING 7: COMPETITIVE MODE TOGGLE
:: -----------------------------------------------------------------------------
:TOGGLE_COMPETITIVE
call :NOTIFY_RESTART_NEEDED
if "%COMPETITIVE%"=="1" (
    set "COMPETITIVE=0"
) else (
    set "COMPETITIVE=1"
)
call :SAVE_STATE
goto MAIN_MENU

:: -----------------------------------------------------------------------------
:: SETTING 8: ADVANCED SETTINGS PAGE 1
:: -----------------------------------------------------------------------------
:MENU_ADV
call :UPDATE_DISP_VARS p1
cls
call :PRINT_HEADER
echo     %THEME%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %WHITE%ADVANCED SETTINGS                                      %THEME%Page 1 / 4 %THEME%│%RESET%
echo     %THEME%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %THEME%[%WHITE%1%THEME%] %WHITE%MTU Size                 : %THEME%[%WHITE%!MTU_DISP!%THEME%]!MTU_SPACES!%THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%2%THEME%] %WHITE%Packets Delay            : %THEME%[%WHITE%!PACKET_DELAY!%THEME%]!PD_SPACES!%THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%3%THEME%] %WHITE%Network Priority         : %THEME%[%WHITE%!NET_PRIORITY!%THEME%]!NP_SPACES!%THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%4%THEME%] %WHITE%Congestion Provider      : %THEME%[%WHITE%!CONG_DISP!%THEME%]!CONG_SPACES!%THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%5%THEME%] %WHITE%Ghast Priority Mode      : %THEME%[%WHITE%!GHAST_PRIO_DISP!%THEME%]!GPRIO_SPACES!%THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%6%THEME%] %WHITE%Power Saving Features    : %THEME%[%WHITE%!POW_SAVE_DISP!%THEME%]!PSAVE_SPACES!%THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %THEME%[%WHITE%N%THEME%] %WHITE%Next Page                                                     %THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%B%THEME%] %WHITE%Back to Main Menu                                             %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
if defined ADV_TEST exit /b 0
set "ADV_CHOICE="
set /p "ADV_CHOICE=    %THEME%> %WHITE%Select Advanced Option: %RESET%"
if defined ADV_CHOICE set "ADV_CHOICE=!ADV_CHOICE: =!"

if "%ADV_CHOICE%"=="1" goto MENU_ADV_MTU
if "%ADV_CHOICE%"=="2" goto MENU_ADV_DELAY
if "%ADV_CHOICE%"=="3" goto MENU_ADV_PRIORITY
if "%ADV_CHOICE%"=="4" goto MENU_CONGESTION
if "%ADV_CHOICE%"=="5" (
    call :NOTIFY_RESTART_NEEDED
    if "!GHAST_PRIORITY!"=="1" (set "GHAST_PRIORITY=0") else (set "GHAST_PRIORITY=1")
    call :SAVE_STATE
    goto MENU_ADV
)
if "%ADV_CHOICE%"=="6" (
    call :NOTIFY_RESTART_NEEDED
    if "!POWER_SAVING!"=="1" (set "POWER_SAVING=0") else (set "POWER_SAVING=1")
    call :SAVE_STATE
    goto MENU_ADV
)
if /i "%ADV_CHOICE%"=="N" goto MENU_ADV_P2
if /i "%ADV_CHOICE%"=="B" goto MAIN_MENU
if /i "%ADV_CHOICE%"=="Q" exit /b 0
if /i "%ADV_CHOICE%"=="X" exit /b 0
goto MENU_ADV

:: -----------------------------------------------------------------------------
:: ADVANCED SETTINGS PAGE 2 (MAINTENANCE & UTILITIES)
:: -----------------------------------------------------------------------------
:MENU_ADV_P2
cls
call :PRINT_HEADER
echo     %THEME%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %WHITE%ADVANCED SETTINGS                                      %THEME%Page 2 / 4 %THEME%│%RESET%
echo     %THEME%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %THEME%[%WHITE%1%THEME%] %WHITE%Flush DNS Cache                                               %THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%2%THEME%] %WHITE%Create Configuration Backup                                   %THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%3%THEME%] %WHITE%Restore Previous Backup                                       %THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%4%THEME%] %WHITE%Reset TCP/IP Stack ^& Winsock                                  %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %THEME%[%WHITE%N%THEME%] %WHITE%Next Page                                                     %THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%P%THEME%] %WHITE%Previous Page                                                 %THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%B%THEME%] %WHITE%Back to Main Menu                                             %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
if defined ADV_TEST exit /b 0
set "P2_CHOICE="
set /p "P2_CHOICE=    %THEME%> %WHITE%Select Utility Option: %RESET%"
if defined P2_CHOICE set "P2_CHOICE=!P2_CHOICE: =!"

if "%P2_CHOICE%"=="1" goto ADV_FLUSH_DNS
if "%P2_CHOICE%"=="2" goto ADV_DO_BACKUP
if "%P2_CHOICE%"=="3" goto ADV_RESTORE_BACKUP
if "%P2_CHOICE%"=="4" goto ADV_RESET_STACK
if /i "%P2_CHOICE%"=="N" goto MENU_ADV_P3
if /i "%P2_CHOICE%"=="P" goto MENU_ADV
if /i "%P2_CHOICE%"=="B" goto MAIN_MENU
if /i "%P2_CHOICE%"=="Q" exit /b 0
if /i "%P2_CHOICE%"=="X" exit /b 0
goto MENU_ADV_P2

:: -----------------------------------------------------------------------------
:: ADVANCED SETTINGS PAGE 3 (SYSTEM TWEAKS, STARTUP & SERVICES)
:: -----------------------------------------------------------------------------
:MENU_ADV_P3
call :UPDATE_DISP_VARS p3
cls
call :PRINT_HEADER
echo     %THEME%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %WHITE%ADVANCED SETTINGS                                      %THEME%Page 3 / 4 %THEME%│%RESET%
echo     %THEME%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %THEME%[%WHITE%1%THEME%] %WHITE%Apply on Windows Startup : %THEME%[%WHITE%!STARTUP_DISP!%THEME%]!STARTUP_SPACES!%THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%2%THEME%] %WHITE%System TCP/IP Tweaks     : %THEME%[%WHITE%!SYS_TWEAKS_DISP!%THEME%]!SYS_TWEAKS_SPACES!%THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%3%THEME%] %WHITE%Hardware NIC Tweaks      : %THEME%[%WHITE%!NIC_START_DISP!%THEME%]!NIC_START_SPACES!%THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%4%THEME%] %WHITE%Minecraft QoS Engine     : %THEME%[%WHITE%!QOS_START_DISP!%THEME%]!QOS_START_SPACES!%THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %THEME%[%WHITE%N%THEME%] %WHITE%Next Page                                                     %THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%P%THEME%] %WHITE%Previous Page                                                 %THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%B%THEME%] %WHITE%Back to Main Menu                                             %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
if defined ADV_TEST exit /b 0
set "P3_CHOICE="
set /p "P3_CHOICE=    %THEME%> %WHITE%Select Setting Option: %RESET%"
if defined P3_CHOICE set "P3_CHOICE=!P3_CHOICE: =!"

if "%P3_CHOICE%"=="1" (
    if "!STARTUP_APPLY!"=="1" (
        set "STARTUP_APPLY=0"
    ) else (
        set "STARTUP_APPLY=1"
    )
    call :SAVE_STATE
    call :SYNC_STARTUP_SILENT
    goto MENU_ADV_P3
)
if "%P3_CHOICE%"=="2" (
    call :NOTIFY_RESTART_NEEDED
    if "!SYSTEM_TWEAKS!"=="1" (
        set "SYSTEM_TWEAKS=0"
    ) else (
        set "SYSTEM_TWEAKS=1"
    )
    call :SAVE_STATE
    goto MENU_ADV_P3
)
if "%P3_CHOICE%"=="3" (
    call :NOTIFY_RESTART_NEEDED
    if "!NIC_TWEAKS_START!"=="1" (
        set "NIC_TWEAKS_START=0"
    ) else (
        set "NIC_TWEAKS_START=1"
    )
    call :SAVE_STATE
    goto MENU_ADV_P3
)
if "%P3_CHOICE%"=="4" (
    call :NOTIFY_RESTART_NEEDED
    if "!QOS_ENGINE_START!"=="1" (
        set "QOS_ENGINE_START=0"
    ) else (
        set "QOS_ENGINE_START=1"
    )
    call :SAVE_STATE
    goto MENU_ADV_P3
)
if /i "%P3_CHOICE%"=="N" goto MENU_ADV_P4
if /i "%P3_CHOICE%"=="P" goto MENU_ADV_P2
if /i "%P3_CHOICE%"=="B" goto MAIN_MENU
if /i "%P3_CHOICE%"=="Q" exit /b 0
if /i "%P3_CHOICE%"=="X" exit /b 0
goto MENU_ADV_P3

:: -----------------------------------------------------------------------------
:: ADVANCED SETTINGS PAGE 4 (UI CUSTOMIZATION & UNINSTALL)
:: -----------------------------------------------------------------------------
:MENU_ADV_P4
call :UPDATE_DISP_VARS p4
cls
call :PRINT_HEADER
echo     %THEME%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %WHITE%ADVANCED SETTINGS                                      %THEME%Page 4 / 4 %THEME%│%RESET%
echo     %THEME%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %THEME%[%WHITE%1%THEME%] %WHITE%Theme Color           : %THEME%[%WHITE%!THEME_COLOR!%THEME%]!THEME_PAD!%THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%2%THEME%] %WHITE%Revert Changes ^& Uninstall                                    %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %THEME%[%WHITE%N%THEME%] %WHITE%Next Page (Page 1)                                            %THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%P%THEME%] %WHITE%Previous Page                                                 %THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%B%THEME%] %WHITE%Back to Main Menu                                             %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
if defined ADV_TEST exit /b 0
set "P4_CHOICE="
set /p "P4_CHOICE=    %THEME%> %WHITE%Select Setting Option: %RESET%"
if defined P4_CHOICE set "P4_CHOICE=!P4_CHOICE: =!"

if "%P4_CHOICE%"=="1" goto MENU_THEME_COLOR
if "%P4_CHOICE%"=="2" goto UNINSTALL_OPENGHAST
if /i "%P4_CHOICE%"=="N" goto MENU_ADV
if /i "%P4_CHOICE%"=="P" goto MENU_ADV_P3
if /i "%P4_CHOICE%"=="B" goto MAIN_MENU
if /i "%P4_CHOICE%"=="Q" exit /b 0
if /i "%P4_CHOICE%"=="X" exit /b 0
goto MENU_ADV_P4

:: -----------------------------------------------------------------------------
:: SUB-MENU: THEME COLOR SELECTION
:: -----------------------------------------------------------------------------
:MENU_THEME_COLOR
cls
call :PRINT_HEADER
echo     %THEME%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %WHITE%SELECT THEME COLOR                                                %THEME%│%RESET%
echo     %THEME%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %THEME%[%WHITE%1%THEME%] %RED%Red (Default)                                                 %THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%2%THEME%] %CYAN%Cyan                                                          %THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%3%THEME%] %GREEN%Green                                                         %THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%4%THEME%] %BLUE%Blue                                                          %THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%5%THEME%] %YELLOW%Yellow                                                        %THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%6%THEME%] %MAGENTA%Magenta                                                       %THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%7%THEME%] %WHITE%White                                                         %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %THEME%[%WHITE%B%THEME%] %WHITE%Back to Advanced Settings                                     %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
set "TC_CHOICE="
set /p "TC_CHOICE=    %THEME%> %WHITE%Select Theme Color: %RESET%"
if defined TC_CHOICE set "TC_CHOICE=!TC_CHOICE: =!"

if "%TC_CHOICE%"=="1" (
    set "THEME_COLOR=Red"
    call :APPLY_THEME
    call :SAVE_STATE
    goto MENU_ADV_P4
)
if "%TC_CHOICE%"=="2" (
    set "THEME_COLOR=Cyan"
    call :APPLY_THEME
    call :SAVE_STATE
    goto MENU_ADV_P4
)
if "%TC_CHOICE%"=="3" (
    set "THEME_COLOR=Green"
    call :APPLY_THEME
    call :SAVE_STATE
    goto MENU_ADV_P4
)
if "%TC_CHOICE%"=="4" (
    set "THEME_COLOR=Blue"
    call :APPLY_THEME
    call :SAVE_STATE
    goto MENU_ADV_P4
)
if "%TC_CHOICE%"=="5" (
    set "THEME_COLOR=Yellow"
    call :APPLY_THEME
    call :SAVE_STATE
    goto MENU_ADV_P4
)
if "%TC_CHOICE%"=="6" (
    set "THEME_COLOR=Magenta"
    call :APPLY_THEME
    call :SAVE_STATE
    goto MENU_ADV_P4
)
if "%TC_CHOICE%"=="7" (
    set "THEME_COLOR=White"
    call :APPLY_THEME
    call :SAVE_STATE
    goto MENU_ADV_P4
)
if /i "%TC_CHOICE%"=="B" goto MENU_ADV_P4
goto MENU_THEME_COLOR

:: -----------------------------------------------------------------------------
:: ADVANCED MAINTENANCE: REVERT CHANGES & UNINSTALL OPENGHAST
:: -----------------------------------------------------------------------------
:UNINSTALL_OPENGHAST
cls
call :PRINT_HEADER
echo     %THEME%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %WHITE%REVERT CHANGES ^& UNINSTALL OPENGHAST                              %THEME%│%RESET%
echo     %THEME%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %WHITE%This will restore Windows stock network defaults,                 %THEME%│%RESET%
echo     %THEME%│  %WHITE%remove startup entries, and uninstall OpenGhast.                  %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %THEME%[%WHITE%Y%THEME%] %WHITE%Confirm and Uninstall             %THEME%[%WHITE%N%THEME%] %WHITE%Cancel                  %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
set "UN_CHOICE="
set /p "UN_CHOICE=    %THEME%> %WHITE%Confirm Uninstall [Y/N]: %RESET%"
if defined UN_CHOICE set "UN_CHOICE=!UN_CHOICE: =!"

if /i "%UN_CHOICE%"=="N" goto MENU_ADV_P4
if /i "%UN_CHOICE%"=="B" goto MENU_ADV_P4
if /i not "%UN_CHOICE%"=="Y" goto UNINSTALL_OPENGHAST

cls
call :PRINT_HEADER
echo     %THEME%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %THEME%│  %WHITE%REVERTING ALL NETWORK CONFIGURATIONS TO STOCK DEFAULTS...         %THEME%│%RESET%
echo     %THEME%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.

call :STOP_OPTIMIZER_CORE

echo     [*] Resetting TCP/IP stack and Winsock catalog...
netsh winsock reset >nul 2>&1
netsh int ip reset >nul 2>&1
netsh int tcp reset >nul 2>&1
netsh int tcp set global autotuninglevel=normal >nul 2>&1
netsh int tcp set global ecncapability=disabled >nul 2>&1
netsh int tcp set global timestamps=disabled >nul 2>&1
netsh int tcp set global rss=enabled >nul 2>&1
netsh int tcp set global nonsackrttresiliency=disabled >nul 2>&1
netsh int tcp set heuristics enabled >nul 2>&1

echo     [*] Removing Windows startup entries and scheduled tasks...
schtasks /delete /tn "OpenGhastStartup" /f >nul 2>&1
reg delete "HKCU\Software\Microsoft\Windows\CurrentVersion\Run" /v "OpenGhast" /f >nul 2>&1

echo.
echo     %GREEN%[✔] Network configuration restored to stock Windows defaults.%RESET%
echo     %GREEN%[✔] Startup entries and background services removed.%RESET%
echo     %GREEN%[✔] OpenGhast successfully uninstalled.%RESET%
echo.
echo     %GRAY%Cleaning up application files and exiting in 3 seconds...%RESET%

set "_CAN_RM_DIR=0"
if /i "%APP_DIR%"=="%APPDATA%\OpenGhast" set "_CAN_RM_DIR=1"
(
    echo @echo off
    echo timeout /t 3 ^>nul
    echo del /f /q "%CONFIG_FILE%" "%DISCLAIMER_FILE%" ^>nul 2^>^&1
    echo rmdir /s /q "%BACKUP_DIR%" ^>nul 2^>^&1
    echo rmdir /s /q "%PRESETS_DIR%" ^>nul 2^>^&1
    if "%_CAN_RM_DIR%"=="1" (
        echo rmdir /s /q "%APP_DIR%" ^>nul 2^>^&1
    )
    echo ^(goto^) 2^>nul ^& del "%%~f0"
) > "%TEMP%\og_uninstall_cleanup.bat"
start "" "%TEMP%\og_uninstall_cleanup.bat"
exit /b 0

:: -----------------------------------------------------------------------------
:: SUB-MENU: MTU SIZE
:: -----------------------------------------------------------------------------
:MENU_ADV_MTU
cls
call :PRINT_HEADER
echo     %THEME%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %WHITE%MTU SIZE                                                          %THEME%│%RESET%
echo     %THEME%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %THEME%[%WHITE%1%THEME%] %WHITE%Automatic (Path MTU Discovery)                                %THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%2%THEME%] %WHITE%Manual (576-1500, Rec: 1400-1500)                             %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %THEME%[%WHITE%B%THEME%] %WHITE%Back to Advanced Settings                                     %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
set "MTU_CHOICE="
set /p "MTU_CHOICE=    %THEME%> %WHITE%Select MTU Option: %RESET%"
if defined MTU_CHOICE set "MTU_CHOICE=!MTU_CHOICE: =!"

if "%MTU_CHOICE%"=="1" (
    call :NOTIFY_RESTART_NEEDED
    set "MTU_AUTO=1"
    set "MTU_VAL=1500"
    call :SAVE_STATE
    goto MENU_ADV
)
if "%MTU_CHOICE%"=="2" (
    set "C_MTU="
    set /p "C_MTU=    %THEME%> %WHITE%Enter MTU Value (576-1500): %RESET%"
    if defined C_MTU set "C_MTU=!C_MTU: =!"
    call :PARSE_INT "!C_MTU!" 576 1500 VALID_MTU
    if defined VALID_MTU (
        call :NOTIFY_RESTART_NEEDED
        set "MTU_AUTO=0"
        set "MTU_VAL=!VALID_MTU!"
        call :SAVE_STATE
        goto MENU_ADV
    )
    echo     %RED%[!] Invalid MTU value. Must be between 576 and 1500.%RESET%
    timeout /t 2 >nul
    goto MENU_ADV_MTU
)
if /i "%MTU_CHOICE%"=="B" goto MENU_ADV
goto MENU_ADV_MTU

:: -----------------------------------------------------------------------------
:: SUB-MENU: PACKETS DELAY (0-6)
:: -----------------------------------------------------------------------------
:MENU_ADV_DELAY
cls
call :PRINT_HEADER
call :CALC_PAD PD_P "  Current Value : [!PACKET_DELAY!]" 68
echo     %THEME%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %WHITE%PACKETS DELAY                                                     %THEME%│%RESET%
echo     %THEME%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %WHITE%Current Value : %THEME%[%WHITE%!PACKET_DELAY!%THEME%]%WHITE%!PD_P!%THEME%│%RESET%
echo     %THEME%│  %WHITE%Allowed Range : 0 - 6 (0 = Fastest / Disabled, 6 = Slowest)       %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %THEME%[%WHITE%B%THEME%] %WHITE%Back to Advanced Settings                                     %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
set "NEW_PD="
set /p "NEW_PD=    %THEME%> %WHITE%Enter Packets Delay (0-6): %RESET%"
if defined NEW_PD set "NEW_PD=!NEW_PD: =!"
if /i "!NEW_PD!"=="B" goto MENU_ADV
call :PARSE_INT "!NEW_PD!" 0 6 VALID_PD
if defined VALID_PD (
    call :NOTIFY_RESTART_NEEDED
    set "PACKET_DELAY=!VALID_PD!"
    call :SAVE_STATE
    goto MENU_ADV
)
echo.
echo     %RED%[!] Invalid value. Enter 0 to 6.%RESET%
timeout /t 2 >nul
goto MENU_ADV_DELAY

:: -----------------------------------------------------------------------------
:: SUB-MENU: NETWORK PRIORITY (0-100)
:: -----------------------------------------------------------------------------
:MENU_ADV_PRIORITY
cls
call :PRINT_HEADER
call :CALC_PAD NP_P "  Current Value : [!NET_PRIORITY!]" 68
echo     %THEME%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %WHITE%NETWORK PRIORITY                                                  %THEME%│%RESET%
echo     %THEME%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %WHITE%Current Value : %THEME%[%WHITE%!NET_PRIORITY!%THEME%]%WHITE%!NP_P!%THEME%│%RESET%
echo     %THEME%│  %WHITE%Allowed Range : 0 - 100 (0 = Fastest / 100 = Slowest)             %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %THEME%[%WHITE%B%THEME%] %WHITE%Back to Advanced Settings                                     %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
if defined ADV_TEST exit /b 0
set "NEW_NP="
set /p "NEW_NP=    %THEME%> %WHITE%Enter Network Priority (0-100): %RESET%"
if defined NEW_NP set "NEW_NP=!NEW_NP: =!"
if /i "!NEW_NP!"=="B" goto MENU_ADV
call :PARSE_INT "!NEW_NP!" 0 100 VALID_NP
if defined VALID_NP (
    call :NOTIFY_RESTART_NEEDED
    set "NET_PRIORITY=!VALID_NP!"
    call :SAVE_STATE
    goto MENU_ADV
)
echo.
echo     %RED%[!] Invalid value. Enter 0 to 100.%RESET%
timeout /t 2 >nul
goto MENU_ADV_PRIORITY

:: -----------------------------------------------------------------------------
:: SUB-MENU: CONGESTION PROVIDER
:: -----------------------------------------------------------------------------
:MENU_CONGESTION
cls
call :PRINT_HEADER
echo     %THEME%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %WHITE%CONGESTION PROVIDER                                               %THEME%│%RESET%
echo     %THEME%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %THEME%[%WHITE%1%THEME%] %WHITE%Default                                                       %THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%2%THEME%] %WHITE%CUBIC                                                         %THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%3%THEME%] %WHITE%NewReno                                                       %THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%4%THEME%] %WHITE%BBR2                                                          %THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%5%THEME%] %WHITE%CTCP                                                          %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %THEME%[%WHITE%B%THEME%] %WHITE%Back to Advanced Settings                                     %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
set "CONG_CHOICE="
set /p "CONG_CHOICE=    %THEME%> %WHITE%Select Congestion Provider: %RESET%"
if defined CONG_CHOICE set "CONG_CHOICE=!CONG_CHOICE: =!"

if "%CONG_CHOICE%"=="1" (
    call :NOTIFY_RESTART_NEEDED
    set "CONGESTION=Default"
    call :SAVE_STATE
    goto MENU_ADV
)
if "%CONG_CHOICE%"=="2" (
    call :NOTIFY_RESTART_NEEDED
    set "CONGESTION=CUBIC"
    call :SAVE_STATE
    goto MENU_ADV
)
if "%CONG_CHOICE%"=="3" (
    call :NOTIFY_RESTART_NEEDED
    set "CONGESTION=NewReno"
    call :SAVE_STATE
    goto MENU_ADV
)
if "%CONG_CHOICE%"=="4" (
    call :NOTIFY_RESTART_NEEDED
    set "CONGESTION=BBR2"
    call :SAVE_STATE
    goto MENU_ADV
)
if "%CONG_CHOICE%"=="5" (
    call :NOTIFY_RESTART_NEEDED
    set "CONGESTION=CTCP"
    call :SAVE_STATE
    goto MENU_ADV
)
if /i "%CONG_CHOICE%"=="B" goto MENU_ADV
goto MENU_CONGESTION

:: -----------------------------------------------------------------------------
:: PRESETS SUBSYSTEM: INITIALIZATION, CREATION, LOADING, SHARING (.ini & .json)
:: -----------------------------------------------------------------------------
:INIT_DEFAULT_PRESETS
if not exist "%PRESETS_DIR%" mkdir "%PRESETS_DIR%" >nul 2>&1
set "_NEED_PRE=0"
if not exist "%PRESETS_DIR%\Responsive (Fastest).ini" set "_NEED_PRE=1"
if not exist "%PRESETS_DIR%\Responsive (Fastest).json" set "_NEED_PRE=1"
if not exist "%PRESETS_DIR%\Balanced.ini" set "_NEED_PRE=1"
if not exist "%PRESETS_DIR%\Balanced.json" set "_NEED_PRE=1"
if not exist "%PRESETS_DIR%\Delayed (Slowest).ini" set "_NEED_PRE=1"
if not exist "%PRESETS_DIR%\Delayed (Slowest).json" set "_NEED_PRE=1"
if not "%PRESETS_VER%"=="2" set "_NEED_PRE=1"
if "%_NEED_PRE%"=="1" (
    setlocal
    set "SMART_PACKETS=1" & set "LATENCY=1" & set "RESPONSIVENESS=100" & set "TUNING=disabled"
    set "CONN_TYPE=Fiber" & set "STABLE=1" & set "COMPETITIVE=1" & set "MTU_AUTO=1" & set "MTU_VAL=1500"
    set "PACKET_DELAY=0" & set "NET_PRIORITY=0" & set "CONGESTION=NewReno" & set "GHAST_PRIORITY=1" & set "POWER_SAVING=0"
    call :WRITE_PRESET_PAIR_BAT "Responsive (Fastest)" 1
    set "SMART_PACKETS=1" & set "LATENCY=128" & set "RESPONSIVENESS=50" & set "TUNING=restricted"
    set "CONN_TYPE=Fiber" & set "STABLE=1" & set "COMPETITIVE=1" & set "MTU_AUTO=1" & set "MTU_VAL=1500"
    set "PACKET_DELAY=3" & set "NET_PRIORITY=50" & set "CONGESTION=Default" & set "GHAST_PRIORITY=1" & set "POWER_SAVING=0"
    call :WRITE_PRESET_PAIR_BAT "Balanced" 2
    set "SMART_PACKETS=1" & set "LATENCY=255" & set "RESPONSIVENESS=1" & set "TUNING=highlyrestricted"
    set "CONN_TYPE=VDSL" & set "STABLE=0" & set "COMPETITIVE=0" & set "MTU_AUTO=1" & set "MTU_VAL=1500"
    set "PACKET_DELAY=6" & set "NET_PRIORITY=10" & set "CONGESTION=CUBIC" & set "GHAST_PRIORITY=1" & set "POWER_SAVING=0"
    call :WRITE_PRESET_PAIR_BAT "Delayed (Slowest)" 3
    endlocal
    if "%PRESETS_VER%" NEQ "2" (
        set "PRESETS_VER=2"
        call :SAVE_STATE
    )
)
exit /b

:WRITE_PRESET_PAIR_BAT
:: Args: %1=name %2=id (Pure Batch INI + Ghast JSON writer, zero PowerShell)
set "_wp_name=%~1"
set "_wp_id=%~2"
set "_wp_jname=!_wp_name:\=\\!"
set "_wp_jname=!_wp_jname:"=\"!"
if "%SMART_PACKETS%"=="1" (set "_j_sp=true") else (set "_j_sp=false")
if "%STABLE%"=="1" (set "_j_stab=true") else (set "_j_stab=false")
if "%COMPETITIVE%"=="1" (set "_j_comp=true") else (set "_j_comp=false")
if "%GHAST_PRIORITY%"=="1" (set "_j_gpm=true") else (set "_j_gpm=false")
if "%POWER_SAVING%"=="0" (set "_j_nps=true") else (set "_j_nps=false")
set "_j_mtu=%MTU_VAL%"
if "%MTU_AUTO%"=="1" set "_j_mtu=0"
set "_j_tune=%TUNING%"
if /i "%TUNING%"=="highlyrestricted" set "_j_tune=highly restricted"
if /i "%CONN_TYPE%"=="VDSL" (set "_j_conn=vdsl") else if /i "%CONN_TYPE%"=="ADSL" (set "_j_conn=adsl") else (set "_j_conn=fiber")
set "_j_cong=cubic"
if /i "%CONGESTION%"=="Default" set "_j_cong=default"
if /i "%CONGESTION%"=="NewReno" set "_j_cong=newreno"
if /i "%CONGESTION%"=="BBR2" set "_j_cong=bbr2"
if /i "%CONGESTION%"=="CTCP" set "_j_cong=ctcp"
if not exist "%PRESETS_DIR%" mkdir "%PRESETS_DIR%" >nul 2>&1
(
    echo SMART_PACKETS=%SMART_PACKETS%
    echo LATENCY=%LATENCY%
    echo RESPONSIVENESS=%RESPONSIVENESS%
    echo TUNING=%TUNING%
    echo CONN_TYPE=%CONN_TYPE%
    echo STABLE=%STABLE%
    echo COMPETITIVE=%COMPETITIVE%
    echo MTU_AUTO=%MTU_AUTO%
    echo MTU_VAL=%MTU_VAL%
    echo PACKET_DELAY=%PACKET_DELAY%
    echo NET_PRIORITY=%NET_PRIORITY%
    echo CONGESTION=%CONGESTION%
    echo GHAST_PRIORITY=%GHAST_PRIORITY%
    echo POWER_SAVING=%POWER_SAVING%
) > "%PRESETS_DIR%\!_wp_name!.ini"
(
    echo {
    echo   "id": !_wp_id!,
    echo   "name": "!_wp_jname!",
    echo   "config": {
    echo     "smartPackets": !_j_sp!,
    echo     "latency": %LATENCY%,
    echo     "responsiveness": %RESPONSIVENESS%,
    echo     "tuning": "!_j_tune!",
    echo     "isConnectionStable": !_j_stab!,
    echo     "connectionType": "!_j_conn!",
    echo     "competitiveMode": !_j_comp!,
    echo     "packetsDelay": %PACKET_DELAY%,
    echo     "networkPriority": %NET_PRIORITY%,
    echo     "congestionProvider": "!_j_cong!",
    echo     "ghastPriorityMode": !_j_gpm!,
    echo     "networkPowerSaving": !_j_nps!,
    echo     "mtu": !_j_mtu!
    echo   }
    echo }
) > "%PRESETS_DIR%\!_wp_name!.json"
exit /b

:MENU_PRESETS
if not exist "%PRESETS_DIR%" call :INIT_DEFAULT_PRESETS
cls
call :PRINT_HEADER
echo     %THEME%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %WHITE%PRESETS                                                           %THEME%│%RESET%
echo     %THEME%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %THEME%[%WHITE%1%THEME%] %WHITE%Load Preset                                                   %THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%2%THEME%] %WHITE%Create Preset                                                 %THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%3%THEME%] %WHITE%Open Presets Folder                                           %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %THEME%[%WHITE%B%THEME%] %WHITE%Back to Main Menu                                             %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
if "%ADV_TEST%"=="presets" exit /b 0
set "PRE_CHOICE="
set /p "PRE_CHOICE=    %THEME%> %WHITE%Select an option: %RESET%"
if defined PRE_CHOICE set "PRE_CHOICE=!PRE_CHOICE: =!"
if /i "!PRE_CHOICE!"=="B" goto MAIN_MENU
if "!PRE_CHOICE!"=="1" goto LOAD_SAVED_PRESET
if "!PRE_CHOICE!"=="2" goto CREATE_PRESET
if "!PRE_CHOICE!"=="3" goto OPEN_PRESETS_FOLDER
goto MENU_PRESETS

:LOAD_SAVED_PRESET
if not exist "%PRESETS_DIR%" call :INIT_DEFAULT_PRESETS
cls
call :PRINT_HEADER
echo     %THEME%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %WHITE%LOAD PRESET                                                       %THEME%│%RESET%
echo     %THEME%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %THEME%│                                                                    │%RESET%
set "P_COUNT=0"
for /f "delims=" %%F in ('dir /b /a-d /o:n "%PRESETS_DIR%\*.ini" 2^>nul') do (
    set /a P_COUNT+=1
    set "P_FILE_!P_COUNT!=%PRESETS_DIR%\%%F"
    set "PL_TEXT=  [!P_COUNT!] %%~nF"
    call :PAD_LINE_68_VAR
)
for /f "delims=" %%F in ('dir /b /a-d /o:n "%PRESETS_DIR%\*.json" 2^>nul') do (
    if not exist "%PRESETS_DIR%\%%~nF.ini" (
        set /a P_COUNT+=1
        set "P_FILE_!P_COUNT!=%PRESETS_DIR%\%%F"
        set "PL_TEXT=  [!P_COUNT!] %%~nF"
        call :PAD_LINE_68_VAR
    )
)
if !P_COUNT! EQU 0 (
    echo     %THEME%│  %GRAY%No presets found in Presets folder.                               %THEME%│%RESET%
)
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %THEME%[%WHITE%B%THEME%] %WHITE%Back to Presets Menu                                          %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
set "LOAD_PICK="
set /p "LOAD_PICK=    %THEME%> %WHITE%Select preset number: %RESET%"
if defined LOAD_PICK set "LOAD_PICK=!LOAD_PICK: =!"
if /i "!LOAD_PICK!"=="B" goto MENU_PRESETS
if !P_COUNT! GTR 0 (
    call :PARSE_INT "!LOAD_PICK!" 1 !P_COUNT! VALID_PICK
    if defined VALID_PICK (
        set "OG_TARGET_PRESET="
        for %%I in ("!VALID_PICK!") do set "OG_TARGET_PRESET=!P_FILE_%%~I!"
        for %%P in ("!OG_TARGET_PRESET!") do (
            set "CHOSEN_NAME=%%~nP"
            set "CHOSEN_EXT=%%~xP"
        )
        if /i "!CHOSEN_EXT!"==".ini" (
            call :LOAD_PRESET_INI "!OG_TARGET_PRESET!"
        ) else (
            call :RUN_PS preset-load >nul 2>&1
            if !errorlevel! EQU 0 call :LOAD_CONFIG_FILE
        )
        if !errorlevel! EQU 0 (
            call :NORMALIZE_CONFIG
            call :NOTIFY_RESTART_NEEDED
            call :SAVE_STATE
            call :UPDATE_DISP_VARS main
            echo.
            echo     %GREEN%[✔] Preset '!CHOSEN_NAME!' loaded successfully!%RESET%
            timeout /t 1 >nul
            goto MENU_PRESETS
        ) else (
            echo.
            echo     %RED%[!] Failed to parse preset file.%RESET%
            timeout /t 1 >nul
            goto LOAD_SAVED_PRESET
        )
    )
)
goto LOAD_SAVED_PRESET

:CREATE_PRESET
cls
call :PRINT_HEADER
echo     %THEME%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %WHITE%CREATE PRESET                                                     %THEME%│%RESET%
echo     %THEME%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %WHITE%Save current settings into a shareable preset (.ini ^& .json).    %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %THEME%[%WHITE%B%THEME%] %WHITE%Back to Presets Menu                                          %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
set "NEW_PRE_NAME="
set /p "NEW_PRE_NAME=    %THEME%> %WHITE%Enter Preset Name: %RESET%"
if not defined NEW_PRE_NAME goto MENU_PRESETS
if /i "!NEW_PRE_NAME!"=="B" goto MENU_PRESETS

set "NEW_PRE_NAME=!NEW_PRE_NAME:/=_!"
set "NEW_PRE_NAME=!NEW_PRE_NAME:\=_!"
set "NEW_PRE_NAME=!NEW_PRE_NAME::=_!"
set "NEW_PRE_NAME=!NEW_PRE_NAME:?=_!"
set "NEW_PRE_NAME=!NEW_PRE_NAME:*=_!"
set "NEW_PRE_NAME=!NEW_PRE_NAME:<=_!"
set "NEW_PRE_NAME=!NEW_PRE_NAME:>=_!"
set "NEW_PRE_NAME=!NEW_PRE_NAME:|=_!"
set "NEW_PRE_NAME=!NEW_PRE_NAME:"=!"
set "NEW_PRE_NAME=!NEW_PRE_NAME:&=_!"
if not defined NEW_PRE_NAME goto CREATE_PRESET

set /a "_PRE_ID=!RANDOM! * 100 + 1"
call :WRITE_PRESET_PAIR_BAT "!NEW_PRE_NAME!" !_PRE_ID!

echo.
echo     %GREEN%[✔] Preset '!NEW_PRE_NAME!' created successfully!%RESET%
echo     %GRAY%Saved to: %PRESETS_DIR%\!NEW_PRE_NAME!.ini ^& .json%RESET%
timeout /t 1 >nul
goto MENU_PRESETS

:OPEN_PRESETS_FOLDER
if not exist "%PRESETS_DIR%" call :INIT_DEFAULT_PRESETS
start "" explorer.exe "%PRESETS_DIR%"
goto MENU_PRESETS

:PAD_LINE_68_VAR
set "PL_SPACES=                                                                    "
set "PL_TMP=!PL_TEXT!"
if defined PL_TMP set "PL_TMP=!PL_TMP:~0,68!"
set "PL_TEXT=!PL_TMP!"
if not defined PL_TMP goto PL_DONE
if not "!PL_TMP:~64!"=="" (set "PL_TMP=!PL_TMP:~64!" & set "PL_SPACES=!PL_SPACES:~64!")
if not "!PL_TMP:~32!"=="" (set "PL_TMP=!PL_TMP:~32!" & set "PL_SPACES=!PL_SPACES:~32!")
if not "!PL_TMP:~16!"=="" (set "PL_TMP=!PL_TMP:~16!" & set "PL_SPACES=!PL_SPACES:~16!")
if not "!PL_TMP:~8!"==""  (set "PL_TMP=!PL_TMP:~8!"  & set "PL_SPACES=!PL_SPACES:~8!")
if not "!PL_TMP:~4!"==""  (set "PL_TMP=!PL_TMP:~4!"  & set "PL_SPACES=!PL_SPACES:~4!")
if not "!PL_TMP:~2!"==""  (set "PL_TMP=!PL_TMP:~2!"  & set "PL_SPACES=!PL_SPACES:~2!")
if not "!PL_TMP:~1!"==""  (set "PL_TMP=!PL_TMP:~1!"  & set "PL_SPACES=!PL_SPACES:~1!")
if defined PL_TMP if defined PL_SPACES set "PL_SPACES=!PL_SPACES:~1!"
:PL_DONE
echo     %THEME%│%WHITE%!PL_TEXT!!PL_SPACES!%THEME%│%RESET%
exit /b

:: -----------------------------------------------------------------------------
:: CORE OPTIMIZER ENGINE (APPLY ALL CONFIGURATIONS)
:: -----------------------------------------------------------------------------
:START_OPTIMIZER
cls
call :PRINT_HEADER
echo     %THEME%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %THEME%│  %WHITE%APPLYING LOW-LATENCY NETWORK SERVICES AND OPTIMIZATIONS...        %THEME%│%RESET%
echo     %THEME%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.

call :START_OPTIMIZER_CORE

call :LOAD_CONFIG_FILE
call :NORMALIZE_CONFIG
set "STATUS=RUNNING"
set "RESTART_NOTE=0"
call :SAVE_STATE

echo.
echo     %GREEN%[✔] Network services started successfully.%RESET%
echo.
echo     %GRAY%Press any key to return to the control panel...%RESET%
pause >nul
goto MAIN_MENU

:START_OPTIMIZER_CORE
if not exist "%BACKUP_DIR%\pre_optimize_backup.reg" (
    echo     [*] Generating pre-optimization registry backup...
    reg export "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" "%BACKUP_DIR%\pre_optimize_backup.reg" /y >nul 2>&1
)
call :RUN_PS start
exit /b

:: -----------------------------------------------------------------------------
:: CORE OPTIMIZER ENGINE (RESTART & STOP SERVICES)
:: -----------------------------------------------------------------------------
:RESTART_OPTIMIZER
cls
call :PRINT_HEADER
echo     %THEME%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %THEME%│  %WHITE%RESTARTING LOW-LATENCY NETWORK SERVICES...                        %THEME%│%RESET%
echo     %THEME%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.

call :STOP_OPTIMIZER_CORE
call :START_OPTIMIZER_CORE

call :LOAD_CONFIG_FILE
call :NORMALIZE_CONFIG
set "STATUS=RUNNING"
set "RESTART_NOTE=0"
call :SAVE_STATE

echo.
echo     %GREEN%[✔] Network services restarted successfully with new settings.%RESET%
echo.
echo     %GRAY%Press any key to return to the control panel...%RESET%
pause >nul
goto MAIN_MENU

:STOP_OPTIMIZER
cls
call :PRINT_HEADER
echo     %THEME%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %THEME%│  %WHITE%STOPPING LOW-LATENCY NETWORK SERVICES...                          %THEME%│%RESET%
echo     %THEME%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.

call :STOP_OPTIMIZER_CORE

set "STATUS=STOPPED"
set "RESTART_NOTE=0"
call :SAVE_STATE

echo.
echo     %GREEN%[✔] Network services stopped and restored successfully.%RESET%
echo.
echo     %GRAY%Press any key to return to the control panel...%RESET%
pause >nul
goto MAIN_MENU

:STOP_OPTIMIZER_CORE
call :RUN_PS stop
exit /b

:: -----------------------------------------------------------------------------
:: ADVANCED UTILITY: FLUSH DNS RESOLVER CACHE
:: -----------------------------------------------------------------------------
:ADV_FLUSH_DNS
cls
call :PRINT_HEADER
echo     %THEME%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %THEME%│  %WHITE%FLUSHING DNS RESOLVER CACHE...                                    %THEME%│%RESET%
echo     %THEME%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
ipconfig /flushdns >nul 2>&1
nbtstat -R >nul 2>&1
nbtstat -RR >nul 2>&1
echo     %GREEN%[✔] DNS resolver cache successfully flushed.%RESET%
echo.
echo     %GRAY%Press any key to return to Utilities...%RESET%
pause >nul
goto MENU_ADV_P2

:: -----------------------------------------------------------------------------
:: ADVANCED UTILITY: CREATE CONFIGURATION BACKUP
:: -----------------------------------------------------------------------------
:ADV_DO_BACKUP
cls
call :PRINT_HEADER
echo     %THEME%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %THEME%│  %WHITE%CREATING CONFIGURATION BACKUP SNAPSHOT...                         %THEME%│%RESET%
echo     %THEME%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
call :RUN_PS backup
echo.
echo     %GRAY%Press any key to return to Utilities...%RESET%
pause >nul
goto MENU_ADV_P2

:: -----------------------------------------------------------------------------
:: ADVANCED UTILITY: RESTORE BACKUP
:: -----------------------------------------------------------------------------
:ADV_RESTORE_BACKUP
cls
call :PRINT_HEADER
echo     %THEME%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %THEME%│  %WHITE%RESTORING CONFIGURATION FROM BACKUP...                            %THEME%│%RESET%
echo     %THEME%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
call :RUN_PS restore
echo.
echo     %GRAY%Press any key to return to Utilities...%RESET%
pause >nul
goto MENU_ADV_P2

:: -----------------------------------------------------------------------------
:: ADVANCED UTILITY: RESET TCP/IP AND WINSOCK
:: -----------------------------------------------------------------------------
:ADV_RESET_STACK
cls
call :PRINT_HEADER
echo     %THEME%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %THEME%│  %WHITE%RESETTING TCP/IP STACK AND WINSOCK CATALOG...                     %THEME%│%RESET%
echo     %THEME%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
echo     [*] Resetting Winsock catalog...
netsh winsock reset >nul 2>&1
echo     [*] Resetting IPv4 stack...
netsh int ip reset >nul 2>&1
echo     [*] Resetting TCP parameters...
netsh int tcp reset >nul 2>&1
echo.
echo     %GREEN%[✔] Network stack successfully reset to factory defaults.%RESET%
echo     %GRAY%A system reboot is recommended to finalize all changes.%RESET%
echo.
echo     %GRAY%Press any key to return to Utilities...%RESET%
pause >nul
goto MENU_ADV_P2

:: -----------------------------------------------------------------------------
:: STARTUP & POWERSHELL ENGINE BRIDGE
:: -----------------------------------------------------------------------------
:SYNC_STARTUP_SILENT
reg delete "HKCU\Software\Microsoft\Windows\CurrentVersion\Run" /v "OpenGhast" /f >nul 2>&1
if not "%STARTUP_APPLY%"=="1" (
    schtasks /delete /tn "OpenGhastStartup" /f >nul 2>&1
    exit /b 0
)
schtasks /create /tn "OpenGhastStartup" /tr "\"!SCRIPT_PATH!\" --startup" /sc onlogon /rl highest /f >nul 2>&1
if errorlevel 1 reg add "HKCU\Software\Microsoft\Windows\CurrentVersion\Run" /v "OpenGhast" /t REG_SZ /d "\"!SCRIPT_PATH!\" --startup" /f >nul 2>&1
exit /b 0

:RUN_PS
set "OG_ACTION=%~1"
set "OG_SELF=%SCRIPT_PATH%"
set "OG_APP_DIR=%APP_DIR%"
set "OG_CONFIG_FILE=%CONFIG_FILE%"
set "OG_BACKUP_DIR=%BACKUP_DIR%"
set "OG_PRESETS_DIR=%PRESETS_DIR%"
set "OG_PS_CMD=$ProgressPreference='SilentlyContinue';$c=[System.IO.File]::ReadAllText($env:OG_SELF,[System.Text.Encoding]::UTF8);$m=[regex]::Match($c,'(?s)#__OG_PS_BEGIN__\r?\n(.*?)\r?\n#__OG_PS_END__');if(-not $m.Success){exit 2};&([ScriptBlock]::Create($m.Groups[1].Value))"
if exist "%SystemRoot%\System32\wscript.exe" (
    set "OG_PS_OUT=%TEMP%\og_ps_out_%RANDOM%_%RANDOM%.tmp"
    set "OG_PS_VBS=%TEMP%\og_ps_run_%RANDOM%_%RANDOM%.vbs"
    if exist "!OG_PS_OUT!" del "!OG_PS_OUT!" >nul 2>&1
    (
        echo Set sh = CreateObject^("WScript.Shell"^)
        echo outFile = sh.ExpandEnvironmentStrings^("%%OG_PS_OUT%%"^)
        echo psCmd = sh.ExpandEnvironmentStrings^("%%OG_PS_CMD%%"^)
        echo q = Chr^(34^)
        echo full = "cmd.exe /d /c chcp 65001 >nul & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command " ^& q ^& psCmd ^& q ^& " > " ^& q ^& outFile ^& q ^& " 2>&1"
        echo WScript.Quit sh.Run^(full, 0, True^)
    ) > "!OG_PS_VBS!"
    start "" /wait "%SystemRoot%\System32\wscript.exe" //B //Nologo "!OG_PS_VBS!"
    set "_OG_PS_RC=!errorlevel!"
    if exist "!OG_PS_VBS!" del "!OG_PS_VBS!" >nul 2>&1
    if exist "!OG_PS_OUT!" (
        type "!OG_PS_OUT!"
        del "!OG_PS_OUT!" >nul 2>&1
    )
    exit /b !_OG_PS_RC!
)
powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "%OG_PS_CMD%"
exit /b %errorlevel%

:: -----------------------------------------------------------------------------
:: SAVE STATE TO CONFIG.INI
:: -----------------------------------------------------------------------------
:SAVE_STATE
(
    echo CONFIG_VER=!CONFIG_VER!
    echo PRESETS_VER=!PRESETS_VER!
    echo SMART_PACKETS=!SMART_PACKETS!
    echo LATENCY=!LATENCY!
    echo RESPONSIVENESS=!RESPONSIVENESS!
    echo TUNING=!TUNING!
    echo CONN_TYPE=!CONN_TYPE!
    echo STABLE=!STABLE!
    echo COMPETITIVE=!COMPETITIVE!
    echo STATUS=!STATUS!
    echo MTU_AUTO=!MTU_AUTO!
    echo MTU_VAL=!MTU_VAL!
    echo PACKET_DELAY=!PACKET_DELAY!
    echo NET_PRIORITY=!NET_PRIORITY!
    echo CONGESTION=!CONGESTION!
    echo GHAST_PRIORITY=!GHAST_PRIORITY!
    echo POWER_SAVING=!POWER_SAVING!
    echo STARTUP_APPLY=!STARTUP_APPLY!
    echo SYSTEM_TWEAKS=!SYSTEM_TWEAKS!
    echo NIC_TWEAKS_START=!NIC_TWEAKS_START!
    echo QOS_ENGINE_START=!QOS_ENGINE_START!
    echo THEME_COLOR=!THEME_COLOR!
) > "%CONFIG_FILE%"
exit /b

:: -----------------------------------------------------------------------------
:: SUBROUTINE: APPLY THEME ACCORDING TO THEME_COLOR
:: -----------------------------------------------------------------------------
:APPLY_THEME
if /i "%THEME_COLOR%"=="Cyan" (
    set "THEME=!CYAN!"
) else if /i "%THEME_COLOR%"=="Green" (
    set "THEME=!GREEN!"
) else if /i "%THEME_COLOR%"=="Blue" (
    set "THEME=!BLUE!"
) else if /i "%THEME_COLOR%"=="Yellow" (
    set "THEME=!YELLOW!"
) else if /i "%THEME_COLOR%"=="Magenta" (
    set "THEME=!MAGENTA!"
) else if /i "%THEME_COLOR%"=="White" (
    set "THEME=!WHITE!"
) else (
    set "THEME_COLOR=Red"
    set "THEME=!RED!"
)
exit /b

:: -----------------------------------------------------------------------------
:: SUBROUTINE: PRINT HEADER (Centered ASCII Logo: OPEN in Theme, GHAST in White)
:: -----------------------------------------------------------------------------
:PRINT_HEADER
title OpenGhast %LOCAL_VER%
echo.
echo      %THEME%   ____  _____  ______ _   _ %WHITE%   _____ _    _           _____ _______ %RESET%
echo      %THEME%  / __ \^|  __ \^|  ____^| \ ^| ^|%WHITE%  / ____^| ^|  ^| ^|   /\    / ____^|__   __^|%RESET%
echo      %THEME% ^| ^|  ^| ^| ^|__) ^| ^|__  ^|  \^| ^|%WHITE% ^| ^|  __^| ^|__^| ^|  /  \  ^| (___    ^| ^|   %RESET%
echo      %THEME% ^| ^|  ^| ^|  ___/^|  __^| ^| . ` ^|%WHITE% ^| ^| ^|_ ^|  __  ^| / /\ \  \___ \   ^| ^|   %RESET%
echo      %THEME% ^| ^|__^| ^| ^|    ^| ^|____^| ^|\  ^|%WHITE% ^| ^|__^| ^| ^|  ^| ^|/ ____ \ ____) ^|  ^| ^|   %RESET%
echo      %THEME%  \____/^| ^|    ^|______^|_^| \_^|%WHITE%  \_____^|_^|  ^|_/_/    \_\_____/   ^|_^|   %RESET%
echo.
exit /b

:: -----------------------------------------------------------------------------
:: SUBROUTINE: PRINT ALL-WHITE GHAST FACE
:: -----------------------------------------------------------------------------
:PRINT_GHAST_FACE
echo.
echo                                  %WHITE%.---------.%RESET%
echo                                 %WHITE%/         /^|%RESET%
echo                                %WHITE%+---------+ ^|%RESET%
echo.
echo                                %WHITE%^|  O   O  ^| ^|%RESET%
echo                                %WHITE%^|    _    ^| ^|%RESET%
echo                                %WHITE%^|   (_)   ^|/%RESET%
echo                                %WHITE%+---------+%RESET%
echo                                  %WHITE%^|^|  ^|^|  ^|^|%RESET%
echo.
exit /b

:: -----------------------------------------------------------------------------
:: FIRST LAUNCH DISCLAIMER
:: -----------------------------------------------------------------------------
:SHOW_DISCLAIMER
cls
call :PRINT_HEADER
set "PCT=%%"
echo     %THEME%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %WHITE%SAFETY DISCLAIMER ^& SYSTEM AGREEMENT                              %THEME%│%RESET%
echo     %THEME%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %YELLOW%1.%WHITE% Everything is %WHITE%"use at your own risk"%WHITE%.                          %THEME%│%RESET%
echo     %THEME%│     %WHITE%We are %RED%NOT LIABLE%WHITE% if you damage your system in any way         %THEME%│%RESET%
echo     %THEME%│     %GRAY%(ex. not following the disclaimers carefully).                 %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %YELLOW%2.%WHITE% An automatic restore backup is generated before any changes:   %THEME%│%RESET%
echo     %THEME%│     %GRAY%Location: !PCT!APPDATA!PCT!\OpenGhast\Backups                          %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %WHITE%Press 'Y' to accept and continue, or 'N' to exit.                 %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %THEME%[%WHITE%Y%THEME%] %WHITE%Accept and Continue                 %THEME%[%WHITE%N%THEME%] %WHITE%Exit Program          %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
if "%ADV_TEST%"=="disclaimer" exit /b 0
set "DISC_CHOICE="
set /p "DISC_CHOICE=    %THEME%> %WHITE%Select [Y/N]: %RESET%"
if defined DISC_CHOICE set "DISC_CHOICE=!DISC_CHOICE: =!"
if /i "!DISC_CHOICE!"=="Y" (
    echo agreed > "%DISCLAIMER_FILE%"
    goto CHECK_UPDATE
)
exit /b 0

#__OG_PS_BEGIN__
$ErrorActionPreference = 'Stop'
$OutputEncoding = [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)

function Invoke-Native {
    param(
        [string]$FilePath,
        [string[]]$ArgumentList = @(),
        [switch]$PassThruOutput
    )
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        if ($PassThruOutput) {
            return (& $FilePath @ArgumentList 2>$null)
        } else {
            & $FilePath @ArgumentList 2>&1 | Out-Null
            return $LASTEXITCODE
        }
    } catch {
        return 1
    } finally {
        $ErrorActionPreference = $prevEap
    }
}

function Get-OgConfig {
    $map = [ordered]@{
        CONFIG_VER       = '1.2'
        PRESETS_VER      = '2'
        SMART_PACKETS    = '1'
        LATENCY          = '1'
        RESPONSIVENESS   = '100'
        TUNING           = 'normal'
        CONN_TYPE        = 'Fiber'
        STABLE           = '1'
        COMPETITIVE      = '1'
        STATUS           = 'STOPPED'
        MTU_AUTO         = '1'
        MTU_VAL          = '1500'
        PACKET_DELAY     = '0'
        NET_PRIORITY     = '0'
        CONGESTION       = 'CUBIC'
        GHAST_PRIORITY   = '1'
        POWER_SAVING     = '0'
        STARTUP_APPLY    = '1'
        SYSTEM_TWEAKS    = '1'
        NIC_TWEAKS_START = '1'
        QOS_ENGINE_START = '1'
        THEME_COLOR      = 'Red'
    }
    $keys = @($map.Keys)
    foreach ($k in $keys) {
        $ev = [Environment]::GetEnvironmentVariable($k)
        if (-not [string]::IsNullOrWhiteSpace($ev)) { $map[$k] = $ev.Trim() }
    }
    if ((Test-Path $env:OG_CONFIG_FILE) -and [string]::IsNullOrWhiteSpace($env:SMART_PACKETS)) {
        foreach ($line in (Get-Content -Path $env:OG_CONFIG_FILE -Encoding UTF8)) {
            $idx = $line.IndexOf('=')
            if ($idx -gt 0) {
                $k = $line.Substring(0, $idx).Trim()
                $v = $line.Substring($idx + 1).Trim()
                if ($map.Contains($k)) { $map[$k] = $v }
            }
        }
    }
    return $map
}

function Save-OgConfig([System.Collections.IDictionary]$cfg) {
    $lines = New-Object System.Collections.Generic.List[string]
    foreach ($k in $cfg.Keys) {
        $lines.Add("$k=$($cfg[$k])")
    }
    [System.IO.File]::WriteAllLines($env:OG_CONFIG_FILE, $lines, [System.Text.UTF8Encoding]::new($false))
}

function Clamp-OgInt($val, [int]$min, [int]$max, [int]$fallback) {
    $parsed = 0
    if ($null -ne $val -and [int]::TryParse([string]$val, [ref]$parsed)) {
        if ($parsed -lt $min) { return $min }
        if ($parsed -gt $max) { return $max }
        return $parsed
    }
    return $fallback
}

function Normalize-Tuning($val) {
    $s = ([string]$val).Trim().ToLowerInvariant() -replace '\s+', ''
    switch ($s) {
        'normal'           { return 'normal' }
        'restricted'       { return 'restricted' }
        'highlyrestricted' { return 'highlyrestricted' }
        'disabled'         { return 'disabled' }
        'experimental'     { return 'experimental' }
        default            { return 'restricted' }
    }
}

function Normalize-ConnType($val) {
    $s = ([string]$val).Trim().ToLowerInvariant()
    switch ($s) {
        'adsl'  { return 'ADSL' }
        'vdsl'  { return 'VDSL' }
        'fiber' { return 'Fiber' }
        default { return 'Fiber' }
    }
}

function Normalize-Congestion($val) {
    $s = ([string]$val).Trim().ToLowerInvariant()
    switch ($s) {
        'default' { return 'Default' }
        'cubic'   { return 'CUBIC' }
        'newreno' { return 'NewReno' }
        'bbr2'    { return 'BBR2' }
        'ctcp'    { return 'CTCP' }
        default   { return 'CUBIC' }
    }
}

function Tuning-ToJson($val) {
    if ($val -eq 'highlyrestricted') { return 'highly restricted' }
    return ([string]$val).ToLowerInvariant()
}

function Build-PresetJsonObject([string]$name, [int]$id, [System.Collections.IDictionary]$cfg) {
    $boolSp   = ($cfg['SMART_PACKETS'] -eq '1')
    $boolStab = ($cfg['STABLE'] -eq '1')
    $boolComp = ($cfg['COMPETITIVE'] -eq '1')
    $boolGpm  = ($cfg['GHAST_PRIORITY'] -eq '1')
    $boolNps  = ($cfg['POWER_SAVING'] -eq '0')
    $mtuOut   = if ($cfg['MTU_AUTO'] -eq '1') { 0 } else { Clamp-OgInt $cfg['MTU_VAL'] 576 1500 1500 }
    return [ordered]@{
        id     = $id
        name   = $name
        config = [ordered]@{
            smartPackets       = $boolSp
            latency            = Clamp-OgInt $cfg['LATENCY'] 1 255 1
            responsiveness     = Clamp-OgInt $cfg['RESPONSIVENESS'] 1 100 100
            tuning             = Tuning-ToJson $cfg['TUNING']
            isConnectionStable = $boolStab
            connectionType     = ([string]$cfg['CONN_TYPE']).ToLowerInvariant()
            competitiveMode    = $boolComp
            packetsDelay       = Clamp-OgInt $cfg['PACKET_DELAY'] 0 6 0
            networkPriority    = Clamp-OgInt $cfg['NET_PRIORITY'] 0 100 0
            congestionProvider = ([string]$cfg['CONGESTION']).ToLowerInvariant()
            ghastPriorityMode  = $boolGpm
            networkPowerSaving = $boolNps
            mtu                = $mtuOut
        }
    }
}

function Write-PresetPair([string]$name, [int]$id, [System.Collections.IDictionary]$cfg, [string]$dir) {
    if (-not (Test-Path $dir)) { $null = New-Item -ItemType Directory -Path $dir -Force }
    $iniLines = @(
        "SMART_PACKETS=$($cfg['SMART_PACKETS'])",
        "LATENCY=$($cfg['LATENCY'])",
        "RESPONSIVENESS=$($cfg['RESPONSIVENESS'])",
        "TUNING=$($cfg['TUNING'])",
        "CONN_TYPE=$($cfg['CONN_TYPE'])",
        "STABLE=$($cfg['STABLE'])",
        "COMPETITIVE=$($cfg['COMPETITIVE'])",
        "MTU_AUTO=$($cfg['MTU_AUTO'])",
        "MTU_VAL=$($cfg['MTU_VAL'])",
        "PACKET_DELAY=$($cfg['PACKET_DELAY'])",
        "NET_PRIORITY=$($cfg['NET_PRIORITY'])",
        "CONGESTION=$($cfg['CONGESTION'])",
        "GHAST_PRIORITY=$($cfg['GHAST_PRIORITY'])",
        "POWER_SAVING=$($cfg['POWER_SAVING'])"
    )
    [System.IO.File]::WriteAllLines((Join-Path $dir "$name.ini"), $iniLines, [System.Text.UTF8Encoding]::new($false))
    $jsonObj = Build-PresetJsonObject -name $name -id $id -cfg $cfg
    $jsonStr = $jsonObj | ConvertTo-Json -Depth 4
    [System.IO.File]::WriteAllText((Join-Path $dir "$name.json"), $jsonStr, [System.Text.UTF8Encoding]::new($false))
}

function Invoke-OgPresetInit {
    $dir = $env:OG_PRESETS_DIR
    $responsive = @{
        SMART_PACKETS='1'; LATENCY='1'; RESPONSIVENESS='100'; TUNING='disabled';
        CONN_TYPE='Fiber'; STABLE='1'; COMPETITIVE='1'; MTU_AUTO='1'; MTU_VAL='1500';
        PACKET_DELAY='0'; NET_PRIORITY='0'; CONGESTION='NewReno'; GHAST_PRIORITY='1'; POWER_SAVING='0'
    }
    $balanced = @{
        SMART_PACKETS='1'; LATENCY='128'; RESPONSIVENESS='50'; TUNING='restricted';
        CONN_TYPE='Fiber'; STABLE='1'; COMPETITIVE='1'; MTU_AUTO='1'; MTU_VAL='1500';
        PACKET_DELAY='3'; NET_PRIORITY='50'; CONGESTION='Default'; GHAST_PRIORITY='1'; POWER_SAVING='0'
    }
    $delayed = @{
        SMART_PACKETS='1'; LATENCY='255'; RESPONSIVENESS='1'; TUNING='highlyrestricted';
        CONN_TYPE='VDSL'; STABLE='0'; COMPETITIVE='0'; MTU_AUTO='1'; MTU_VAL='1500';
        PACKET_DELAY='6'; NET_PRIORITY='10'; CONGESTION='CUBIC'; GHAST_PRIORITY='1'; POWER_SAVING='0'
    }
    Write-PresetPair -name 'Responsive (Fastest)' -id 1 -cfg $responsive -dir $dir
    Write-PresetPair -name 'Balanced'             -id 2 -cfg $balanced   -dir $dir
    Write-PresetPair -name 'Delayed (Slowest)'    -id 3 -cfg $delayed    -dir $dir
}

function Invoke-OgPresetList {
    $dir = $env:OG_PRESETS_DIR
    $out = $env:OG_PRESET_LIST
    if (-not (Test-Path $dir)) { return }
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $entries = New-Object System.Collections.Generic.List[string]
    foreach ($f in (Get-ChildItem -Path $dir -Filter '*.ini' -File -ErrorAction SilentlyContinue | Sort-Object Name)) {
        if ($seen.Add($f.BaseName)) {
            $safeLabel = ($f.BaseName -replace '\|', '-' -replace '!', '')
            if ($safeLabel.Length -gt 58) { $safeLabel = $safeLabel.Substring(0, 58) }
            $entries.Add("$safeLabel|$($f.FullName)")
        }
    }
    foreach ($f in (Get-ChildItem -Path $dir -Filter '*.json' -File -ErrorAction SilentlyContinue | Sort-Object Name)) {
        if ($seen.Add($f.BaseName)) {
            $safeLabel = ($f.BaseName -replace '\|', '-' -replace '!', '')
            if ($safeLabel.Length -gt 58) { $safeLabel = $safeLabel.Substring(0, 58) }
            $entries.Add("$safeLabel|$($f.FullName)")
        }
    }
    if (-not [string]::IsNullOrWhiteSpace($out)) {
        [System.IO.File]::WriteAllLines($out, $entries, [System.Text.UTF8Encoding]::new($false))
    }
    return ,$entries.ToArray()
}

function Invoke-OgPresetLoad([string]$filePath, [System.Collections.IDictionary]$curCfg) {
    if (-not (Test-Path $filePath)) { throw "Preset file missing." }
    $merged = [ordered]@{}
    foreach ($k in $curCfg.Keys) { $merged[$k] = $curCfg[$k] }
    $ext = [System.IO.Path]::GetExtension($filePath).ToLowerInvariant()
    if ($ext -eq '.ini') {
        $allowedKeys = @(
            'SMART_PACKETS','LATENCY','RESPONSIVENESS','TUNING','CONN_TYPE',
            'STABLE','COMPETITIVE','MTU_AUTO','MTU_VAL','PACKET_DELAY',
            'NET_PRIORITY','CONGESTION','GHAST_PRIORITY','POWER_SAVING'
        )
        foreach ($line in (Get-Content -Path $filePath -Encoding UTF8)) {
            $idx = $line.IndexOf('=')
            if ($idx -gt 0) {
                $k = $line.Substring(0, $idx).Trim().ToUpperInvariant()
                $v = $line.Substring($idx + 1).Trim()
                if ($allowedKeys -contains $k) { $merged[$k] = $v }
            }
        }
    } elseif ($ext -eq '.json') {
        $parsed = (Get-Content -Path $filePath -Raw -Encoding UTF8) | ConvertFrom-Json
        if ($parsed -is [System.Array]) { $parsed = $parsed[0] }
        if ($null -eq $parsed) { throw "Empty JSON preset." }
        $cObj = if ($parsed.PSObject.Properties['config']) { $parsed.config } else { $parsed }
        if ($cObj.PSObject.Properties['smartPackets']) { $merged['SMART_PACKETS'] = if ([bool]$cObj.smartPackets) { '1' } else { '0' } }
        if ($cObj.PSObject.Properties['latency'])      { $merged['LATENCY'] = [string](Clamp-OgInt $cObj.latency 1 255 1) }
        if ($cObj.PSObject.Properties['responsiveness']) {
            $rVal = Clamp-OgInt $cObj.responsiveness 0 100 100
            if ($rVal -eq 0) { $rVal = 100 }
            $merged['RESPONSIVENESS'] = [string]$rVal
        }
        if ($cObj.PSObject.Properties['tuning'])             { $merged['TUNING'] = Normalize-Tuning $cObj.tuning }
        if ($cObj.PSObject.Properties['isConnectionStable']) { $merged['STABLE'] = if ([bool]$cObj.isConnectionStable) { '1' } else { '0' } }
        if ($cObj.PSObject.Properties['connectionType'])     { $merged['CONN_TYPE'] = Normalize-ConnType $cObj.connectionType }
        if ($cObj.PSObject.Properties['competitiveMode'])    { $merged['COMPETITIVE'] = if ([bool]$cObj.competitiveMode) { '1' } else { '0' } }
        if ($cObj.PSObject.Properties['packetsDelay'])       { $merged['PACKET_DELAY'] = [string](Clamp-OgInt $cObj.packetsDelay 0 6 0) }
        if ($cObj.PSObject.Properties['networkPriority'])    { $merged['NET_PRIORITY'] = [string](Clamp-OgInt $cObj.networkPriority 0 100 0) }
        if ($cObj.PSObject.Properties['congestionProvider']) { $merged['CONGESTION'] = Normalize-Congestion $cObj.congestionProvider }
        if ($cObj.PSObject.Properties['ghastPriorityMode'])  { $merged['GHAST_PRIORITY'] = if ([bool]$cObj.ghastPriorityMode) { '1' } else { '0' } }
        if ($cObj.PSObject.Properties['networkPowerSaving']) { $merged['POWER_SAVING'] = if ([bool]$cObj.networkPowerSaving) { '0' } else { '1' } }
        if ($cObj.PSObject.Properties['mtu']) {
            $mInt = Clamp-OgInt $cObj.mtu 0 1500 0
            if ($mInt -eq 0) {
                $merged['MTU_AUTO'] = '1'; $merged['MTU_VAL'] = '1500'
            } elseif ($mInt -ge 576) {
                $merged['MTU_AUTO'] = '0'; $merged['MTU_VAL'] = [string]$mInt
            }
        }
    }
    return $merged
}

function Get-PrimaryNicContext {
    $allNics = [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces() | Where-Object {
        $_.OperationalStatus -eq [System.Net.NetworkInformation.OperationalStatus]::Up -and
        $_.NetworkInterfaceType -ne [System.Net.NetworkInformation.NetworkInterfaceType]::Loopback -and
        $_.NetworkInterfaceType -ne [System.Net.NetworkInformation.NetworkInterfaceType]::Tunnel
    }
    $candidates = New-Object System.Collections.Generic.List[object]
    foreach ($ni in $allNics) {
        $ipProps = $null
        try { $ipProps = $ni.GetIPProperties() } catch { continue }
        $hasGw = ($ipProps.GatewayAddresses | Where-Object { $_.Address.AddressFamily -eq 'InterNetwork' -and $_.Address.ToString() -ne '0.0.0.0' }).Count -gt 0
        $desc = "$($ni.Name) $($ni.Description)"
        $isVirt = $desc -match 'Hyper-V|vEthernet|VMware|VirtualBox|TAP-|Wintun|WireGuard|Tailscale|ZeroTier|Radmin|Hamachi|Bluetooth|Loopback'
        $ifIdx = 0
        try { $ifIdx = $ipProps.GetIPv4Properties().Index } catch {}
        $candidates.Add([PSCustomObject]@{
            Id          = $ni.Id
            Name        = $ni.Name
            Description = $ni.Description
            Speed       = [long]$ni.Speed
            IfIndex     = $ifIdx
            HasGateway  = $hasGw
            IsVirtual   = $isVirt
        })
    }
    $primary = $candidates | Sort-Object @{Expression={-not $_.HasGateway}}, @{Expression={$_.IsVirtual}}, @{Expression={-$_.Speed}}, IfIndex | Select-Object -First 1
    $classPath = $null
    $eeeSupported = $false
    if ($primary) {
        $baseClass = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e972-e325-11ce-bfc1-08002be10318}'
        foreach ($sub in (Get-ChildItem -Path $baseClass -ErrorAction SilentlyContinue)) {
            try {
                $p = Get-ItemProperty -Path $sub.PSPath -Name 'NetCfgInstanceId' -ErrorAction SilentlyContinue
                if ($p -and [string]::Equals($p.NetCfgInstanceId, $primary.Id, 'OrdinalIgnoreCase')) {
                    $classPath = $sub.PSPath -replace '^Microsoft\.PowerShell\.Core\\Registry::HKEY_LOCAL_MACHINE\\', 'HKLM:\'
                    $eeeParam = "$($sub.PSPath)\Ndi\Params\*EEE"
                    if (Test-Path $eeeParam) {
                        $tp = (Get-ItemProperty -Path $eeeParam -Name 'Type' -ErrorAction SilentlyContinue).Type
                        $e0 = Test-Path "$eeeParam\Enum"
                        if ($tp -eq 'enum' -and $e0) {
                            $enumProps = Get-ItemProperty -Path "$eeeParam\Enum" -ErrorAction SilentlyContinue
                            if ($enumProps -and $enumProps.PSObject.Properties['0']) { $eeeSupported = $true }
                        }
                    }
                    break
                }
            } catch {}
        }
    }
    $activeIfGuids = New-Object System.Collections.Generic.List[string]
    if ($primary -and $primary.Id) { $activeIfGuids.Add($primary.Id) }
    $ifRoot = 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces'
    foreach ($sub in (Get-ChildItem -Path $ifRoot -ErrorAction SilentlyContinue)) {
        try {
            $props = Get-ItemProperty -Path $sub.PSPath -ErrorAction SilentlyContinue
            $ip1 = if ($props.PSObject.Properties['IPAddress']) { [string]$props.IPAddress } else { '' }
            $ip2 = if ($props.PSObject.Properties['DhcpIPAddress']) { [string]$props.DhcpIPAddress } else { '' }
            if (($ip1 -and $ip1 -ne '0.0.0.0' -and $ip1 -notlike '169.254.*') -or ($ip2 -and $ip2 -ne '0.0.0.0' -and $ip2 -notlike '169.254.*')) {
                if ($activeIfGuids -notcontains $sub.PSChildName) { $activeIfGuids.Add($sub.PSChildName) }
            }
        } catch {}
    }
    $maxLink = 1000000000L
    if ($allNics) {
        $speeds = @($allNics | Where-Object { $_.Speed -gt 0 } | ForEach-Object { [long]$_.Speed })
        if ($speeds.Count -gt 0) { $maxLink = ($speeds | Measure-Object -Maximum).Maximum }
    }
    return [PSCustomObject]@{
        Primary       = $primary
        ClassPath     = $classPath
        EeeSupported  = $eeeSupported
        ActiveIfGuids = @($activeIfGuids)
        MaxLinkSpeed  = $maxLink
    }
}

function Read-RegSnap([string]$path, [string]$name) {
    $res = [ordered]@{ Path=$path; Name=$name; Existed=$false; Kind='DWord'; Value=$null }
    try {
        if (Test-Path $path) {
            $item = Get-Item -Path $path -ErrorAction Stop
            if ($null -ne $item.GetValue($name, $null)) {
                $res.Existed = $true
                $res.Kind    = $item.GetValueKind($name).ToString()
                $res.Value   = $item.GetValue($name, $null, 'DoNotExpandEnvironmentNames')
            }
        }
    } catch {}
    return $res
}

function Set-RegVal([string]$path, [string]$name, $value, [string]$kind = 'DWord') {
    if (-not (Test-Path $path)) { $null = New-Item -Path $path -Force }
    Set-ItemProperty -Path $path -Name $name -Value $value -Type $kind -Force
}

function Restore-RegSnap($entry) {
    $path = [string]$entry.Path
    $name = [string]$entry.Name
    if ([bool]$entry.Existed) {
        if (-not (Test-Path $path)) { $null = New-Item -Path $path -Force }
        $kind = [string]$entry.Kind
        $val = $entry.Value
        if ($kind -eq 'DWord' -and $null -ne $val) {
            $parsed64 = [long]0
            if ([long]::TryParse(([string]$val), [ref]$parsed64)) {
                $val = [BitConverter]::ToInt32([BitConverter]::GetBytes([long]$parsed64), 0)
            }
        }
        Set-ItemProperty -Path $path -Name $name -Value $val -Type $kind -Force
    } else {
        if (Test-Path $path) {
            Remove-ItemProperty -Path $path -Name $name -ErrorAction SilentlyContinue
        }
    }
}

function Get-NetshSnapshot {
    $tcpGlobal = @{}
    foreach ($ln in (Invoke-Native 'netsh' @('int','tcp','show','global') -PassThruOutput)) {
        if ($ln -match '^\s*(.+?)\s*:\s*(\S.+?)\s*$') {
            $k = $Matches[1].Trim().ToLowerInvariant()
            $v = $Matches[2].Trim().ToLowerInvariant()
            $tcpGlobal[$k] = $v
        }
    }
    $heur = 'enabled'
    foreach ($ln in (Invoke-Native 'netsh' @('int','tcp','show','heuristics') -PassThruOutput)) {
        if ($ln -match 'Window Scaling heuristics\s*:\s*(\S+)') { $heur = $Matches[1].Trim().ToLowerInvariant() }
    }
    $supp = @{}
    $curTpl = ''
    foreach ($ln in (Invoke-Native 'netsh' @('int','tcp','show','supplemental') -PassThruOutput)) {
        if ($ln -match 'Template\s*:\s*(\S+)') { $curTpl = $Matches[1].Trim().ToLowerInvariant() }
        if ($curTpl -and $ln -match 'Congestion Control Provider\s*:\s*(\S+)') {
            $supp[$curTpl] = $Matches[1].Trim().ToLowerInvariant()
        }
    }
    $autoMap = @{ 'normal'='normal'; 'restricted'='restricted'; 'highlyrestricted'='highlyrestricted'; 'disabled'='disabled'; 'experimental'='experimental' }
    $autoVal = $tcpGlobal['receive window auto-tuning level']
    if (-not $autoMap.ContainsKey($autoVal)) { $autoVal = 'normal' }
    return [ordered]@{
        autotuning  = $autoVal
        ecn         = if ($tcpGlobal['ecn capability'] -eq 'enabled') { 'enabled' } else { 'disabled' }
        timestamps  = if ($tcpGlobal['rfc 1323 timestamps'] -eq 'enabled') { 'enabled' } else { 'disabled' }
        rss         = if ($tcpGlobal['receive-side scaling state'] -eq 'disabled') { 'disabled' } else { 'enabled' }
        rsc         = if ($tcpGlobal['receive segment coalescing state'] -eq 'disabled') { 'disabled' } else { 'enabled' }
        nonsack     = if ($tcpGlobal['non sack rtt resiliency'] -eq 'enabled') { 'enabled' } else { 'disabled' }
        dca         = if ($tcpGlobal['direct cache access (dca)'] -eq 'enabled') { 'enabled' } else { 'disabled' }
        initialrto  = Clamp-OgInt $tcpGlobal['initial rto'] 300 3000 3000
        heuristics  = if ($heur -eq 'disabled') { 'disabled' } else { 'enabled' }
        internet    = if ($supp.ContainsKey('internet')) { $supp['internet'] } else { 'default' }
        datacenter  = if ($supp.ContainsKey('datacenter')) { $supp['datacenter'] } else { 'default' }
        compat      = if ($supp.ContainsKey('compat')) { $supp['compat'] } else { 'default' }
    }
}

function Find-MaxPathMtu([string]$hostOverride = '') {
    $target = $hostOverride
    if ([string]::IsNullOrWhiteSpace($target)) {
        $gw = Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue | Sort-Object RouteMetric | Select-Object -First 1 -ExpandProperty NextHop
        if ($gw -and $gw -ne '0.0.0.0') { $target = '1.1.1.1' }
    }
    if ([string]::IsNullOrWhiteSpace($target)) { return 1500 }
    $ping = New-Object System.Net.NetworkInformation.Ping
    try {
        $optBasic = New-Object System.Net.NetworkInformation.PingOptions(64, $false)
        $ok = $false
        foreach ($probe in @('1.1.1.1', '8.8.8.8')) {
            try {
                $r = $ping.Send($probe, 1000, ([byte[]]::new(32)), $optBasic)
                if ($r.Status -eq 'Success') { $target = $probe; $ok = $true; break }
            } catch {}
        }
        if (-not $ok) {
            $gw = Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue | Sort-Object RouteMetric | Select-Object -First 1 -ExpandProperty NextHop
            if ($gw -and $gw -ne '0.0.0.0') {
                try {
                    $r = $ping.Send($gw, 800, ([byte[]]::new(32)), $optBasic)
                    if ($r.Status -eq 'Success') { $target = $gw; $ok = $true }
                } catch {}
            }
        }
        if (-not $ok) { return 0 }
        $optDf = New-Object System.Net.NetworkInformation.PingOptions(64, $true)
        $bufFull = New-Object byte[] 1472
        for ($i = 0; $i -lt $bufFull.Length; $i++) { $bufFull[$i] = 97 }
        $rFull = $ping.Send($target, 1000, $bufFull, $optDf)
        if ($rFull.Status -eq 'Success') { return 1500 }
        $low = 576; $high = 1499; $maxGood = 0
        while ($low -le $high) {
            $mid = [int][math]::Floor(($low + $high) / 2)
            $sz = [math]::Max(0, $mid - 28)
            $buf = New-Object byte[] $sz
            for ($i = 0; $i -lt $sz; $i++) { $buf[$i] = 97 }
            $rep = $ping.Send($target, 1000, $buf, $optDf)
            if ($rep.Status -eq 'Success') { $maxGood = $mid; $low = $mid + 1 } else { $high = $mid - 1 }
        }
        return $maxGood
    } finally {
        $ping.Dispose()
    }
}

function Capture-OgBaseline([string]$snapFile) {
    if (Test-Path $snapFile) { return }
    $ctx = Get-PrimaryNicContext
    $regList = New-Object System.Collections.Generic.List[object]
    $regTargets = @(
        @('HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters', @('Tcp1323Opts','GlobalMaxTcpWindowSize','TcpWindowSize','MaxUserPort','TcpTimedWaitDelay','DefaultTTL','SackOpts','EnablePMTUDiscovery','EnableICMPRedirect','EnablePMTUBHDetect','TcpMaxConnectRetransmissions','TcpMaxDataRetransmissions','TcpInitialRTT','KeepAliveTime','KeepAliveInterval','MinRtoMs','EnableDCA','EnableWscale')),
        @('HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile', @('NetworkThrottlingIndex','SystemResponsiveness')),
        @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\Psched', @('NonBestEffortLimit')),
        @('HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\ServiceProvider', @('DnsPriority','HostsPriority','LocalPriority','NetbtPriority')),
        @('HKLM:\SYSTEM\CurrentControlSet\Services\LanmanServer\Parameters', @('IRPStackSize','SizReqBuf','Size')),
        @('HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management', @('DisablePagingExecutive','LargeSystemCache')),
        @('HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\QoS', @('Do not use NLA')),
        @('HKLM:\SYSTEM\CurrentControlSet\Services\Dnscache\Parameters', @('NegativeCacheTime','NegativeSOACacheTime','NetFailureCacheTime'))
    )
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\MSMQ') {
        $regTargets += ,@('HKLM:\SOFTWARE\Microsoft\MSMQ\Parameters', @('TCPNoDelay'))
    }
    foreach ($pair in $regTargets) {
        foreach ($vName in $pair[1]) { $regList.Add((Read-RegSnap $pair[0] $vName)) }
    }
    foreach ($guid in $ctx.ActiveIfGuids) {
        $p = "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$guid"
        foreach ($vName in @('TcpAckFrequency','TcpDelAckTicks','TCPNoDelay','MTU','TcpInitialRTT')) {
            $regList.Add((Read-RegSnap $p $vName))
        }
    }
    if ($ctx.ClassPath) {
        foreach ($vName in @('*EEE','*GreenEthernet','*PowerSavingMode','*GigabitLite','*FlowControl','MIMOPowerSaveMode','PowerSavingMode','EnableGreenEthernet','PnPCapabilities')) {
            $regList.Add((Read-RegSnap $ctx.ClassPath $vName))
        }
    }
    $nicMtu = $null
    $pmSnap = $null
    if ($ctx.Primary) {
        try {
            $ipIf = Get-NetIPInterface -InterfaceIndex $ctx.Primary.IfIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue
            if ($ipIf) { $nicMtu = [int]$ipIf.NlMtuBytes }
        } catch {}
        if (-not $ctx.Primary.IsVirtual) {
            try {
                $pm = Get-NetAdapterPowerManagement -Name $ctx.Primary.Name -ErrorAction SilentlyContinue
                if ($pm) {
                    $pmSnap = [ordered]@{
                        Name = $ctx.Primary.Name
                        AllowComputerToTurnOffDevice = [string]$pm.AllowComputerToTurnOffDevice
                    }
                }
            } catch {}
        }
    }
    $diagSnap = $null
    try {
        $d = Get-CimInstance Win32_Service -Filter "Name='DiagTrack'" -ErrorAction SilentlyContinue
        if ($d) { $diagSnap = [ordered]@{ Name='DiagTrack'; StartMode=[string]$d.StartMode; State=[string]$d.State } }
    } catch {}
    $snap = [ordered]@{
        CapturedAtUtc = [DateTime]::UtcNow.ToString('o')
        PrimaryNic    = $ctx.Primary
        ClassPath     = $ctx.ClassPath
        NicMtu        = $nicMtu
        PowerMgmt     = $pmSnap
        DiagTrack     = $diagSnap
        Netsh         = Get-NetshSnapshot
        Registry      = @($regList)
    }
    if (-not (Test-Path $env:OG_BACKUP_DIR)) { $null = New-Item -ItemType Directory -Path $env:OG_BACKUP_DIR -Force }
    [System.IO.File]::WriteAllText($snapFile, ($snap | ConvertTo-Json -Depth 6), [System.Text.UTF8Encoding]::new($false))
}

function Invoke-OgStart([System.Collections.IDictionary]$cfg) {
    $snapFile = Join-Path $env:OG_BACKUP_DIR 'baseline_snapshot.json'
    Capture-OgBaseline -snapFile $snapFile
    $ctx = Get-PrimaryNicContext

    $sysTweaks = ($cfg['SYSTEM_TWEAKS'] -eq '1')
    $smartPkt  = ($cfg['SMART_PACKETS'] -eq '1')
    $nicTweaks = ($cfg['NIC_TWEAKS_START'] -eq '1')
    $qosEngine = ($cfg['QOS_ENGINE_START'] -eq '1')
    $ghastPrio = ($cfg['GHAST_PRIORITY'] -eq '1')
    $powSave   = ($cfg['POWER_SAVING'] -eq '1')
    $stable    = ($cfg['STABLE'] -eq '1')
    $comp      = ($cfg['COMPETITIVE'] -eq '1')
    $lat       = Clamp-OgInt $cfg['LATENCY'] 1 255 1
    $resp      = Clamp-OgInt $cfg['RESPONSIVENESS'] 1 100 100
    $delay     = Clamp-OgInt $cfg['PACKET_DELAY'] 0 6 0
    $prio      = Clamp-OgInt $cfg['NET_PRIORITY'] 0 100 0
    $tuning    = Normalize-Tuning $cfg['TUNING']
    $connType  = Normalize-ConnType $cfg['CONN_TYPE']
    $cong      = Normalize-Congestion $cfg['CONGESTION']
    $needsRestart = $false

    if ($sysTweaks) {
        Write-Host '    [*] Configuring Windows TCP/IP global parameters...'
        $null = Invoke-Native 'netsh' @('int','tcp','set','global',"autotuninglevel=$tuning")
        $ecn = if ($stable) { 'enabled' } else { 'disabled' }
        $rsc = if ($stable) { 'enabled' } else { 'disabled' }
        $null = Invoke-Native 'netsh' @('int','tcp','set','global',"ecncapability=$ecn")
        $null = Invoke-Native 'netsh' @('int','tcp','set','global','timestamps=disabled')
        $null = Invoke-Native 'netsh' @('int','tcp','set','global','rss=enabled')
        $null = Invoke-Native 'netsh' @('int','tcp','set','global',"rsc=$rsc")
        $null = Invoke-Native 'netsh' @('int','tcp','set','global','nonsackrttresiliency=disabled')
        $null = Invoke-Native 'netsh' @('int','tcp','set','global','dca=enabled')
        $null = Invoke-Native 'netsh' @('int','tcp','set','global','chimney=disabled')
        $rto = if ($stable) { 2000 } else { 3000 }
        $null = Invoke-Native 'netsh' @('int','tcp','set','global',"initialrto=$rto")
        $null = Invoke-Native 'netsh' @('int','tcp','set','heuristics','disabled')
        $null = Invoke-Native 'netsh' @('interface','isatap','set','state=disabled')
        $null = Invoke-Native 'netsh' @('int','ip','set','global','taskoffload=enabled')
        $null = Invoke-Native 'netsh' @('int','tcp','set','supplemental','template=custom','icw=10')

        Write-Host '    [*] Applying core TCP/IP stack and system priority registry tweaks...'
        $tcpKey = 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters'
        Set-RegVal $tcpKey 'Tcp1323Opts' 1
        Set-RegVal $tcpKey 'SackOpts' 1
        Set-RegVal $tcpKey 'MaxUserPort' 65534
        Set-RegVal $tcpKey 'TcpTimedWaitDelay' 30
        Set-RegVal $tcpKey 'EnablePMTUDiscovery' 1
        Set-RegVal $tcpKey 'EnablePMTUBHDetect' 0
        Set-RegVal $tcpKey 'EnableICMPRedirect' 1
        Set-RegVal $tcpKey 'KeepAliveTime' 300000
        Set-RegVal $tcpKey 'KeepAliveInterval' 1000
        if (-not $comp) {
            $curTtl = (Read-RegSnap $tcpKey 'DefaultTTL')
            if (-not $curTtl.Existed -or [int]$curTtl.Value -ne 64) { $needsRestart = $true }
            Set-RegVal $tcpKey 'DefaultTTL' 64
        }

        $mmKey = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'
        $maxThr = [BitConverter]::ToInt32([BitConverter]::GetBytes([uint32]4294967295), 0)
        Set-RegVal $mmKey 'NetworkThrottlingIndex' $maxThr
        $sysResp = [int][math]::Round($prio * 0.2)
        Set-RegVal $mmKey 'SystemResponsiveness' $sysResp

        Set-RegVal 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Psched' 'NonBestEffortLimit' 0
        Set-RegVal 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\QoS' 'Do not use NLA' '1' 'String'

        $spOffset = [int][math]::Floor($prio / 10)
        $spKey = 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\ServiceProvider'
        Set-RegVal $spKey 'LocalPriority' (4 + $spOffset)
        Set-RegVal $spKey 'HostsPriority' (5 + $spOffset)
        Set-RegVal $spKey 'DnsPriority'   (6 + $spOffset)
        Set-RegVal $spKey 'NetbtPriority' (7 + $spOffset)

        $lanKey = 'HKLM:\SYSTEM\CurrentControlSet\Services\LanmanServer\Parameters'
        Set-RegVal $lanKey 'IRPStackSize' 32
        Set-RegVal $lanKey 'SizReqBuf' 17424
        Set-RegVal $lanKey 'Size' 3

        $memKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management'
        Set-RegVal $memKey 'DisablePagingExecutive' 1
        Set-RegVal $memKey 'LargeSystemCache' 0

        if (Test-Path 'HKLM:\SOFTWARE\Microsoft\MSMQ') {
            Set-RegVal 'HKLM:\SOFTWARE\Microsoft\MSMQ\Parameters' 'TCPNoDelay' 1
        }
        try {
            $dt = Get-Service -Name 'DiagTrack' -ErrorAction SilentlyContinue
            if ($dt -and $dt.Status -eq 'Running') {
                Stop-Service -Name 'DiagTrack' -Force -ErrorAction SilentlyContinue
                $null = Invoke-Native 'sc.exe' @('config','DiagTrack','start=','disabled')
            }
        } catch {}
    }

    Write-Host '    [*] Applying connection profile parameters...'
    $tcpKey = 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters'
    $initRtt = switch ($connType) { 'Fiber' { 2000 }; 'VDSL' { 3000 }; 'ADSL' { 4000 } }
    $dataRet = switch ($connType) { 'Fiber' { 3 };    'VDSL' { 5 };    'ADSL' { 7 } }
    $connRet = switch ($connType) { 'Fiber' { 2 };    'VDSL' { 3 };    'ADSL' { 4 } }
    if (-not $stable) {
        if ($dataRet -lt 5) { $dataRet = 5 }
        if ($connRet -lt 3) { $connRet = 3 }
    }
    Set-RegVal $tcpKey 'TcpInitialRTT' $initRtt
    Set-RegVal $tcpKey 'TcpMaxDataRetransmissions' $dataRet
    Set-RegVal $tcpKey 'TcpMaxConnectRetransmissions' $connRet

    if ($smartPkt) {
        Write-Host '    [*] Initializing Smart Packets engine and DNS cache tuning...'
        foreach ($guid in $ctx.ActiveIfGuids) {
            $ifPath = "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$guid"
            if (Test-Path $ifPath) {
                $oldAck = (Read-RegSnap $ifPath 'TcpAckFrequency')
                $oldNod = (Read-RegSnap $ifPath 'TCPNoDelay')
                $oldDel = (Read-RegSnap $ifPath 'TcpDelAckTicks')
                if ((-not $oldAck.Existed -or [int]$oldAck.Value -ne $lat) -or
                    (-not $oldNod.Existed -or [int]$oldNod.Value -ne 1) -or
                    (-not $oldDel.Existed -or [int]$oldDel.Value -ne $delay)) {
                    $needsRestart = $true
                }
                Set-RegVal $ifPath 'TcpAckFrequency' $lat
                Set-RegVal $ifPath 'TCPNoDelay' 1
                Set-RegVal $ifPath 'TcpDelAckTicks' $delay
            }
        }
        $dnsKey = 'HKLM:\SYSTEM\CurrentControlSet\Services\Dnscache\Parameters'
        Set-RegVal $dnsKey 'NegativeCacheTime' 0
        Set-RegVal $dnsKey 'NegativeSOACacheTime' 0
        Set-RegVal $dnsKey 'NetFailureCacheTime' 0
    }

    # Congestion provider with Windows build compatibility check & CUBIC fallback
    $reqCong = $cong.ToLowerInvariant()
    if ($reqCong -ne 'default') {
        Write-Host "    [*] Configuring TCP congestion provider ($cong)..."
        $osBuild = [Environment]::OSVersion.Version.Build
        $appliedOk = $true
        foreach ($tpl in @('internet', 'datacenter', 'compat')) {
            $rc = Invoke-Native 'netsh' @('int','tcp','set','supplemental',"template=$tpl","congestionprovider=$reqCong")
            if ($rc -ne 0 -and $tpl -eq 'internet') { $appliedOk = $false }
        }
        if (-not $appliedOk -or ($reqCong -eq 'bbr2' -and ($osBuild -lt 22621 -or $osBuild -ge 22631))) {
            Write-Host "    [!] $cong is unavailable on Windows build $osBuild. Falling back to CUBIC." -ForegroundColor Yellow
            foreach ($tpl in @('internet', 'datacenter', 'compat')) {
                $null = Invoke-Native 'netsh' @('int','tcp','set','supplemental',"template=$tpl",'congestionprovider=cubic')
            }
        }
    } else {
        foreach ($tpl in @('internet', 'datacenter', 'compat')) {
            $null = Invoke-Native 'netsh' @('int','tcp','set','supplemental',"template=$tpl",'congestionprovider=default')
        }
    }

    # MTU (Auto Path MTU Discovery or Manual)
    $targetMtu = 0
    if ($cfg['MTU_AUTO'] -eq '1') {
        Write-Host '    [*] Running Path MTU Discovery...'
        $discovered = Find-MaxPathMtu
        if ($discovered -ge 576) {
            $targetMtu = $discovered
            $cfg['MTU_VAL'] = [string]$discovered
            Save-OgConfig $cfg
            Write-Host "    [+] Optimal Path MTU detected: $targetMtu"
        }
    } else {
        $targetMtu = Clamp-OgInt $cfg['MTU_VAL'] 576 1500 1500
    }
    if ($targetMtu -ge 576 -and $ctx.Primary) {
        try {
            $curIf = Get-NetIPInterface -InterfaceIndex $ctx.Primary.IfIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue
            if ($curIf -and [int]$curIf.NlMtuBytes -ne $targetMtu) {
                Set-NetIPInterface -InterfaceIndex $ctx.Primary.IfIndex -AddressFamily IPv4 -NlMtuBytes $targetMtu -ErrorAction Stop
            }
        } catch {
            $null = Invoke-Native 'netsh' @('int','ipv4','set','subinterface',$ctx.Primary.Name,"mtu=$targetMtu",'store=persistent')
        }
        $pIfPath = "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$($ctx.Primary.Id)"
        if (Test-Path $pIfPath) {
            $oldMtu = (Read-RegSnap $pIfPath 'MTU')
            if (-not $oldMtu.Existed -or [int]$oldMtu.Value -ne $targetMtu) { $needsRestart = $true }
            Set-RegVal $pIfPath 'MTU' $targetMtu
        }
    }

    # Minecraft QoS Engine (DSCP 63 + optional 1-99% outgoing link throttle)
    if ($qosEngine) {
        Write-Host '    [*] Configuring Minecraft QoS Engine...'
        Get-NetQosPolicy -PolicyStore localhost -ErrorAction SilentlyContinue | Where-Object { $_.Name -like 'MinecraftQoS*' } | Remove-NetQosPolicy -Confirm:$false -ErrorAction SilentlyContinue
        if ($comp -or $resp -lt 100) {
            $apps = @(
                @{ Tag='JavaW';   Exe='javaw.exe' },
                @{ Tag='Java';    Exe='java.exe' },
                @{ Tag='Client';  Exe='minecraft.exe' },
                @{ Tag='Bedrock'; Exe='Minecraft.Windows.exe' }
            )
            foreach ($a in $apps) {
                $pName = "MinecraftQoS_$($a.Tag)"
                $parms = @{
                    Name                      = $pName
                    AppPathNameMatchCondition = $a.Exe
                    DSCPAction                = 63
                    NetworkProfile            = 'All'
                    PolicyStore               = 'localhost'
                    ErrorAction               = 'SilentlyContinue'
                }
                if ($resp -lt 100) {
                    $bps = [long][math]::Max(1, [math]::Floor($ctx.MaxLinkSpeed * ($resp / 100.0)))
                    $parms['IPDstPortMatchCondition']            = 25565
                    $parms['IPProtocolMatchCondition']           = 'Both'
                    $parms['ThrottleRateActionBitsPerSecond']    = $bps
                }
                New-NetQosPolicy @parms | Out-Null
            }
        }
    }

    # Ghast Priority Mode (Process High Priority + BITS Background Priority Throttle with PID guard)
    if ($ghastPrio) {
        Write-Host '    [*] Applying Minecraft process priority and BITS host throttling...'
        Get-Process -Name 'javaw','java','minecraft','Minecraft.Windows' -ErrorAction SilentlyContinue | ForEach-Object {
            try { $_.PriorityClass = [System.Diagnostics.ProcessPriorityClass]::High } catch {}
        }
        try {
            $svc = Get-CimInstance Win32_Service -Filter "Name='BITS'" -ErrorAction SilentlyContinue
            if ($svc -and $svc.ProcessId -gt 0) {
                $bp = Get-Process -Id $svc.ProcessId -ErrorAction SilentlyContinue
                if ($bp) {
                    $bitsRec = [ordered]@{
                        ProcessId         = $bp.Id
                        StartTimeUtcTicks = $bp.StartTime.ToUniversalTime().Ticks
                        PriorityClass     = $bp.PriorityClass.ToString()
                    }
                    [System.IO.File]::WriteAllText((Join-Path $env:OG_BACKUP_DIR 'bits_priority.json'), ($bitsRec | ConvertTo-Json), [System.Text.UTF8Encoding]::new($false))
                    $bp.PriorityClass = [System.Diagnostics.ProcessPriorityClass]::BelowNormal
                }
            }
        } catch {}
    }

    # Hardware NIC Tweaks & Adapter Power Saving (*EEE / NDI / Power Management)
    if ($nicTweaks -and $ctx.Primary) {
        Write-Host '    [*] Applying hardware NIC and adapter power optimizations...'
        $nName = $ctx.Primary.Name
        $null = Invoke-Native 'netsh' @('int','ip','set','interface',$nName,'routerdiscovery=disabled','forcearpnd=enabled')
        $null = Invoke-Native 'netsh' @('int','ipv4','set','subinterface',$nName,'dynamicportrange=49152','numberofports=16384')
        if (-not $powSave) {
            if (-not $ctx.Primary.IsVirtual) {
                Disable-NetAdapterPowerManagement -Name $nName -ErrorAction SilentlyContinue | Out-Null
            }
            if ($ctx.ClassPath) {
                if ($ctx.EeeSupported) {
                    $curE = Read-RegSnap $ctx.ClassPath '*EEE'
                    if (-not $curE.Existed -or [string]$curE.Value -ne '0') { $needsRestart = $true }
                    Set-RegVal $ctx.ClassPath '*EEE' '0' 'String'
                }
                foreach ($pv in @('*GreenEthernet','*PowerSavingMode','*GigabitLite','EnableGreenEthernet','MIMOPowerSaveMode','PowerSavingMode')) {
                    $curPv = Read-RegSnap $ctx.ClassPath $pv
                    if ($curPv.Existed -and [string]$curPv.Value -ne '0') {
                        Set-RegVal $ctx.ClassPath $pv '0' $curPv.Kind
                        $needsRestart = $true
                    }
                }
            }
        }
    }

    if ($needsRestart -and $ctx.Primary -and -not $ctx.Primary.IsVirtual) {
        Write-Host "    [*] Restarting primary adapter '$($ctx.Primary.Name)' to apply hardware settings..."
        Restart-NetAdapter -Name $ctx.Primary.Name -Confirm:$false -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 1200
    }
}

function Invoke-OgStop {
    $snapFile = Join-Path $env:OG_BACKUP_DIR 'baseline_snapshot.json'
    $ctx = Get-PrimaryNicContext
    $needsRestart = $false

    if (Test-Path $snapFile) {
        Write-Host '    [*] Restoring registry and network baseline from snapshot...'
        $snap = (Get-Content -Path $snapFile -Raw -Encoding UTF8) | ConvertFrom-Json
        foreach ($entry in $snap.Registry) {
            $p = [string]$entry.Path
            $n = [string]$entry.Name
            if ($p -like '*\Interfaces\*' -or $p -like '*\Control\Class\*' -or $n -eq 'DefaultTTL') {
                $cur = Read-RegSnap $p $n
                if ($cur.Existed -ne [bool]$entry.Existed -or ([string]$cur.Value -ne [string]$entry.Value)) {
                    $needsRestart = $true
                }
            }
            Restore-RegSnap $entry
        }
        if ($snap.Netsh) {
            Write-Host '    [*] Restoring Windows netsh TCP/IP baseline...'
            $ns = $snap.Netsh
            $null = Invoke-Native 'netsh' @('int','tcp','set','global',"autotuninglevel=$($ns.autotuning)")
            $null = Invoke-Native 'netsh' @('int','tcp','set','global',"ecncapability=$($ns.ecn)")
            $null = Invoke-Native 'netsh' @('int','tcp','set','global',"timestamps=$($ns.timestamps)")
            $null = Invoke-Native 'netsh' @('int','tcp','set','global',"rss=$($ns.rss)")
            $null = Invoke-Native 'netsh' @('int','tcp','set','global',"rsc=$($ns.rsc)")
            $null = Invoke-Native 'netsh' @('int','tcp','set','global',"nonsackrttresiliency=$($ns.nonsack)")
            $null = Invoke-Native 'netsh' @('int','tcp','set','global',"dca=$($ns.dca)")
            $null = Invoke-Native 'netsh' @('int','tcp','set','global',"initialrto=$($ns.initialrto)")
            $null = Invoke-Native 'netsh' @('int','tcp','set','heuristics',"$($ns.heuristics)")
            foreach ($tpl in @('internet','datacenter','compat')) {
                $prov = if ($ns.PSObject.Properties[$tpl]) { $ns.$tpl } else { 'default' }
                $null = Invoke-Native 'netsh' @('int','tcp','set','supplemental',"template=$tpl","congestionprovider=$prov")
            }
        }
        if ($snap.PrimaryNic -and $null -ne $snap.NicMtu) {
            try {
                Set-NetIPInterface -InterfaceIndex ([int]$snap.PrimaryNic.IfIndex) -AddressFamily IPv4 -NlMtuBytes ([int]$snap.NicMtu) -ErrorAction SilentlyContinue
            } catch {}
        }
        if ($snap.PowerMgmt -and $snap.PowerMgmt.Name) {
            Enable-NetAdapterPowerManagement -Name $snap.PowerMgmt.Name -ErrorAction SilentlyContinue | Out-Null
        }
        if ($snap.DiagTrack) {
            try {
                $sm = switch ($snap.DiagTrack.StartMode) { 'Auto' { 'auto' }; 'Manual' { 'demand' }; 'Disabled' { 'disabled' }; default { 'auto' } }
                $null = Invoke-Native 'sc.exe' @('config','DiagTrack','start=',$sm)
                if ($snap.DiagTrack.State -eq 'Running') { Start-Service -Name 'DiagTrack' -ErrorAction SilentlyContinue }
            } catch {}
        }
        Remove-Item -Path $snapFile -Force -ErrorAction SilentlyContinue
    } else {
        Write-Host '    [*] Restoring Windows default TCP/IP parameters...'
        $regFallback = Join-Path $env:OG_BACKUP_DIR 'pre_optimize_backup.reg'
        if (Test-Path $regFallback) { $null = Invoke-Native 'reg.exe' @('import',$regFallback) }
        $mmKey = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'
        Set-RegVal $mmKey 'NetworkThrottlingIndex' 10
        Set-RegVal $mmKey 'SystemResponsiveness' 20
        $null = Invoke-Native 'netsh' @('int','tcp','set','global','autotuninglevel=normal')
        $null = Invoke-Native 'netsh' @('int','tcp','set','global','ecncapability=disabled')
        $null = Invoke-Native 'netsh' @('int','tcp','set','global','timestamps=disabled')
        $null = Invoke-Native 'netsh' @('int','tcp','set','global','rss=enabled')
        $null = Invoke-Native 'netsh' @('int','tcp','set','global','rsc=enabled')
        $null = Invoke-Native 'netsh' @('int','tcp','set','global','nonsackrttresiliency=disabled')
        $null = Invoke-Native 'netsh' @('int','tcp','set','global','initialrto=3000')
        $null = Invoke-Native 'netsh' @('int','tcp','set','heuristics','enabled')
        foreach ($tpl in @('internet','datacenter','compat')) {
            $null = Invoke-Native 'netsh' @('int','tcp','set','supplemental',"template=$tpl",'congestionprovider=default')
        }
    }

    Write-Host '    [*] Removing Minecraft QoS policies and restoring process priorities...'
    Get-NetQosPolicy -PolicyStore localhost -ErrorAction SilentlyContinue | Where-Object { $_.Name -like 'MinecraftQoS*' } | Remove-NetQosPolicy -Confirm:$false -ErrorAction SilentlyContinue
    Get-Process -Name 'javaw','java','minecraft','Minecraft.Windows' -ErrorAction SilentlyContinue | ForEach-Object {
        try { if ($_.PriorityClass -eq [System.Diagnostics.ProcessPriorityClass]::High) { $_.PriorityClass = [System.Diagnostics.ProcessPriorityClass]::Normal } } catch {}
    }

    $bitsFile = Join-Path $env:OG_BACKUP_DIR 'bits_priority.json'
    if (Test-Path $bitsFile) {
        try {
            $br = (Get-Content -Path $bitsFile -Raw -Encoding UTF8) | ConvertFrom-Json
            $bp = Get-Process -Id ([int]$br.ProcessId) -ErrorAction SilentlyContinue
            if ($bp -and $bp.StartTime.ToUniversalTime().Ticks -eq [long]$br.StartTimeUtcTicks) {
                $bp.PriorityClass = [Enum]::Parse([System.Diagnostics.ProcessPriorityClass], [string]$br.PriorityClass)
            }
        } catch {}
        Remove-Item -Path $bitsFile -Force -ErrorAction SilentlyContinue
    }

    if ($needsRestart -and $ctx.Primary -and -not $ctx.Primary.IsVirtual) {
        Write-Host "    [*] Restarting primary adapter '$($ctx.Primary.Name)' to finalize rollback..."
        Restart-NetAdapter -Name $ctx.Primary.Name -Confirm:$false -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 1200
    }
}

function Invoke-OgStartupSync([System.Collections.IDictionary]$cfg) {
    $enabled = ($cfg['STARTUP_APPLY'] -eq '1')
    $taskName = 'OpenGhastStartup'
    $null = Invoke-Native 'reg.exe' @('delete','HKCU\Software\Microsoft\Windows\CurrentVersion\Run','/v','OpenGhast','/f')
    if ($enabled) {
        $actionCmd = "`"$($env:OG_SELF)`" --startup"
        try {
            $act = New-ScheduledTaskAction -Execute 'cmd.exe' -Argument "/c `"$actionCmd`""
            $trg = New-ScheduledTaskTrigger -AtLogOn -User ([System.Security.Principal.WindowsIdentity]::GetCurrent().Name)
            $prn = New-ScheduledTaskPrincipal -UserId ([System.Security.Principal.WindowsIdentity]::GetCurrent().Name) -LogonType Interactive -RunLevel Highest
            $set = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable
            Register-ScheduledTask -TaskName $taskName -Action $act -Trigger $trg -Principal $prn -Settings $set -Force | Out-Null
        } catch {
            New-Item -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Force -ErrorAction SilentlyContinue | Out-Null
            Set-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name 'OpenGhast' -Value "`"$($env:OG_SELF)`" --startup" -Force -ErrorAction SilentlyContinue
        }
    } else {
        try { Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue } catch {}
    }
}

function Invoke-OgBackup {
    $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
    $dir = Join-Path $env:OG_BACKUP_DIR "snapshot_$stamp"
    $null = New-Item -ItemType Directory -Path $dir -Force
    $null = Invoke-Native 'reg.exe' @('export','HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters',(Join-Path $dir 'tcpip.reg'),'/y')
    $null = Invoke-Native 'reg.exe' @('export','HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile',(Join-Path $dir 'mmcss.reg'),'/y')
    Copy-Item -Path $env:OG_CONFIG_FILE -Destination (Join-Path $dir 'config.ini') -Force -ErrorAction SilentlyContinue
    Capture-OgBaseline -snapFile (Join-Path $dir 'baseline_snapshot.json')
    if (-not (Test-Path (Join-Path $env:OG_BACKUP_DIR 'pre_optimize_backup.reg'))) {
        Copy-Item -Path (Join-Path $dir 'tcpip.reg') -Destination (Join-Path $env:OG_BACKUP_DIR 'pre_optimize_backup.reg') -Force -ErrorAction SilentlyContinue
    }
    Write-Host "    [✔] Backup successfully created at:" -ForegroundColor Green
    Write-Host "        $dir" -ForegroundColor White
}

function Invoke-OgRestore {
    $latestSnap = Get-ChildItem -Path $env:OG_BACKUP_DIR -Directory -Filter 'snapshot_*' -ErrorAction SilentlyContinue | Sort-Object Name -Descending | Select-Object -First 1
    $regPre = Join-Path $env:OG_BACKUP_DIR 'pre_optimize_backup.reg'
    $baseJson = Join-Path $env:OG_BACKUP_DIR 'baseline_snapshot.json'
    if (Test-Path $baseJson) {
        Invoke-OgStop
        Write-Host '    [✔] Registry and network state restored from pre-optimization snapshot.' -ForegroundColor Green
    } elseif ($latestSnap) {
        if (Test-Path (Join-Path $latestSnap.FullName 'baseline_snapshot.json')) {
            Copy-Item -Path (Join-Path $latestSnap.FullName 'baseline_snapshot.json') -Destination $baseJson -Force
            Invoke-OgStop
        }
        if (Test-Path (Join-Path $latestSnap.FullName 'tcpip.reg')) {
            $null = Invoke-Native 'reg.exe' @('import',(Join-Path $latestSnap.FullName 'tcpip.reg'))
        }
        Write-Host "    [✔] Snapshot '$($latestSnap.Name)' restored successfully." -ForegroundColor Green
    } elseif (Test-Path $regPre) {
        $null = Invoke-Native 'reg.exe' @('import',$regPre)
        Write-Host '    [✔] Pre-optimization registry backup restored.' -ForegroundColor Green
    } else {
        Write-Host '    [!] No backup snapshot was found.' -ForegroundColor Yellow
    }
}

$cfg = Get-OgConfig
switch ($env:OG_ACTION) {
    'start'        { Invoke-OgStart $cfg }
    'stop'         { Invoke-OgStop }
    'startup-sync' { Invoke-OgStartupSync $cfg }
    'preset-init'  { Invoke-OgPresetInit }
    'preset-list'  { $null = Invoke-OgPresetList }
    'preset-save'  { Write-PresetPair -name $env:OG_PRESET_NAME -id ([DateTimeOffset]::UtcNow.ToUnixTimeSeconds() % 1000000) -cfg $cfg -dir $env:OG_PRESETS_DIR }
    'preset-load'  { $merged = Invoke-OgPresetLoad -filePath $env:OG_TARGET_PRESET -curCfg $cfg; Save-OgConfig $merged }
    'backup'       { Invoke-OgBackup }
    'restore'      { Invoke-OgRestore }
    default        { exit 1 }
}
#__OG_PS_END__
