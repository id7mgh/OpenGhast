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
set "LOCAL_VER=1.1"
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

:: Admin Elevation Verification
net session >nul 2>&1
if %errorlevel% neq 0 (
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

:: Internal Test and Silent Startup Arguments
if "%~1"=="--test-page1" (
    set "ADV_TEST=1"
    goto INIT_CONFIG
)
if "%~1"=="--test-page2" (
    set "ADV_TEST=2"
    goto INIT_CONFIG
)
if "%~1"=="--test-page3" (
    set "ADV_TEST=3"
    goto INIT_CONFIG
)
if "%~1"=="--test-page4" (
    set "ADV_TEST=4"
    goto INIT_CONFIG
)
if "%~1"=="--test-priority" (
    set "ADV_TEST=priority"
    goto INIT_CONFIG
)
if "%~1"=="--test-disclaimer" (
    goto SHOW_DISCLAIMER
)
if "%~1"=="--test-update" (
    set "REMOTE_VER=1.2"
    goto PROMPT_UPDATE
)
if "%~1"=="--test-presets" (
    goto MENU_PRESETS
)
if "%~1"=="--startup" (
    set "IS_SILENT_START=1"
    goto INIT_CONFIG
)

:: First-Launch Disclaimer Agreement Check
if not exist "%DISCLAIMER_FILE%" goto SHOW_DISCLAIMER

:CHECK_UPDATE
cls
echo.
echo.
echo.
echo.
echo.
call :PRINT_GHAST_FACE
echo                        %GRAY%Checking for OpenGhast updates...%RESET%

set "REMOTE_VER="
:: 1. Primary check: Fetch version from files/updator on GitHub repo
for /f "tokens=*" %%V in ('curl.exe -s -L --max-time 4 "https://raw.githubusercontent.com/id7mgh/OpenGhast/main/files/updator" 2^>nul') do (
    set "REMOTE_VER=%%V"
)

:: 2. Fallback check: GitHub Releases API if updator file was unreachable
if not defined REMOTE_VER (
    for /f "tokens=2 delims=:, " %%A in ('curl.exe -s -L --max-time 4 "https://api.github.com/repos/id7mgh/OpenGhast/releases/latest" 2^>nul ^| findstr /i "tag_name"') do (
        set "REMOTE_VER=%%~A"
    )
)

if defined REMOTE_VER (
    set "REMOTE_VER=!REMOTE_VER:v=!"
    set "REMOTE_VER=!REMOTE_VER:V=!"
    set "REMOTE_VER=!REMOTE_VER: =!"
)

if not defined REMOTE_VER goto INIT_CONFIG
if "%REMOTE_VER%"=="%LOCAL_VER%" goto INIT_CONFIG

:: Semantic Version Comparison (Major.Minor)
for /f "tokens=1,2 delims=." %%A in ("%LOCAL_VER%") do (
    set "LOC_MAJ=%%A"
    set "LOC_MIN=%%B"
)
for /f "tokens=1,2 delims=." %%A in ("!REMOTE_VER!") do (
    set "REM_MAJ=%%A"
    set "REM_MIN=%%B"
)
if not defined LOC_MIN set "LOC_MIN=0"
if not defined REM_MIN set "REM_MIN=0"

set "IS_NEWER=0"
if !REM_MAJ! GTR !LOC_MAJ! set "IS_NEWER=1"
if !REM_MAJ! EQU !LOC_MAJ! if !REM_MIN! GTR !LOC_MIN! set "IS_NEWER=1"

if "!IS_NEWER!"=="0" goto INIT_CONFIG

:PROMPT_UPDATE
cls
call :PRINT_HEADER
set "UP_TXT=  UPDATE AVAILABLE: %LOCAL_VER%  ──^> %REMOTE_VER%"
set "UP_SPACES=                                          "
set "UP_TMP=%LOCAL_VER%%REMOTE_VER%"
:UP_PAD_LOOP
if defined UP_TMP (
    set "UP_SPACES=!UP_SPACES:~1!"
    set "UP_TMP=!UP_TMP:~1!"
    goto UP_PAD_LOOP
)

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
        if %%~zF GTR 1000 set "DL_OK=1"
    )
)
if "!DL_OK!"=="0" (
    curl.exe -s -L --max-time 15 "https://raw.githubusercontent.com/id7mgh/OpenGhast/main/OpenGhast.bat" -o "%NEW_BAT%"
    if exist "%NEW_BAT%" (
        for %%F in ("%NEW_BAT%") do (
            if %%~zF GTR 1000 set "DL_OK=1"
        )
    )
)

if "!DL_OK!"=="1" (
    echo.
    echo     %GREEN%Update downloaded successfully. Restarting...%RESET%
    timeout /t 1 >nul
    set "TARGET_BAT=%~f0"
    (
        echo @echo off
        echo timeout /t 2 ^>nul
        echo copy /y "%NEW_BAT%" "!TARGET_BAT!" ^>nul
        echo del "%NEW_BAT%" ^>nul
        echo start "" "!TARGET_BAT!"
        echo exit
    ) > "%TEMP%\og_updater.bat"
    start "" "%TEMP%\og_updater.bat"
    exit /b 0
)
echo.
echo     %RED%Update download failed. Continuing with current version...%RESET%
timeout /t 2 >nul
goto INIT_CONFIG

:INIT_CONFIG
if not exist "%CONFIG_FILE%" (
    (
        echo SMART_PACKETS=1
        echo LATENCY=1
        echo RESPONSIVENESS=0
        echo TUNING=normal
        echo CONN_TYPE=Fiber
        echo STABLE=1
        echo COMPETITIVE=1
        echo STATUS=STOPPED
        echo MTU_AUTO=1
        echo MTU_VAL=1500
        echo PACKET_DELAY=0
        echo NET_PRIORITY=63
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

for /f "usebackq tokens=1,2 delims==" %%A in ("%CONFIG_FILE%") do (
    set "%%A=%%B"
)

if "%SMART_PACKETS%"=="" set "SMART_PACKETS=1"
if "%LATENCY%"=="" set "LATENCY=1"
if "%RESPONSIVENESS%"=="" set "RESPONSIVENESS=0"
if "%TUNING%"=="" set "TUNING=normal"
if "%CONN_TYPE%"=="" set "CONN_TYPE=Fiber"
if "%STABLE%"=="" set "STABLE=1"
if "%COMPETITIVE%"=="" set "COMPETITIVE=1"
if "%STATUS%"=="" set "STATUS=STOPPED"
if "%MTU_AUTO%"=="" set "MTU_AUTO=1"
if "%MTU_VAL%"=="" set "MTU_VAL=1500"
if "%PACKET_DELAY%"=="" set "PACKET_DELAY=0"
if "%NET_PRIORITY%"=="" set "NET_PRIORITY=63"
if "%CONGESTION%"=="" set "CONGESTION=CUBIC"
if "%GHAST_PRIORITY%"=="" set "GHAST_PRIORITY=1"
if "%POWER_SAVING%"=="" set "POWER_SAVING=0"
if "%STARTUP_APPLY%"=="" set "STARTUP_APPLY=1"
if "%SYSTEM_TWEAKS%"=="" set "SYSTEM_TWEAKS=1"
if "%NIC_TWEAKS_START%"=="" set "NIC_TWEAKS_START=1"
if "%QOS_ENGINE_START%"=="" set "QOS_ENGINE_START=1"
if "%THEME_COLOR%"=="" set "THEME_COLOR=Red"

set "RESTART_NOTE=0"
call :APPLY_THEME

:: Ensure Windows Startup key is active if default enabled
if "%STARTUP_APPLY%"=="1" (
    reg add "HKCU\Software\Microsoft\Windows\CurrentVersion\Run" /v "OpenGhast" /t REG_SZ /d ""%APP_DIR%\OpenGhast.bat" --startup" /f >nul 2>&1
)

call :INIT_DEFAULT_PRESETS

if "%IS_SILENT_START%"=="1" (
    call :START_OPTIMIZER_CORE
    set "STATUS=RUNNING"
    call :SAVE_STATE
    exit /b 0
)

if "%ADV_TEST%"=="1" goto MENU_ADV
if "%ADV_TEST%"=="2" goto MENU_ADV_P2
if "%ADV_TEST%"=="3" goto MENU_ADV_P3
if "%ADV_TEST%"=="4" goto MENU_ADV_P4
if "%ADV_TEST%"=="priority" goto MENU_ADV_PRIORITY

:MAIN_MENU
call :UPDATE_DISP_VARS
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
if "%STATUS%"=="RUNNING" set "SRV_LINE=Stop Services        : %THEME%[%WHITE%Running%THEME%]                              "
if "%STATUS%"=="RUNNING" if "%RESTART_NOTE%"=="1" set "SRV_LINE=Stop Services        : %THEME%[%WHITE%Running%THEME%] %YELLOW%(Restart to apply changes)%RESET%   "
if not "%STATUS%"=="RUNNING" set "SRV_LINE=Start Services       : %THEME%[%WHITE%Stopped%THEME%]                              "
echo     %THEME%│  %THEME%[%WHITE%S%THEME%] %WHITE%!SRV_LINE!%THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
set "CHOICE="
set /p "CHOICE=    %THEME%> %WHITE%Select an option: %RESET%"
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
:: DISPLAY PADDING AND FORMATTING HELPER (Ensures exact 68 inner characters)
:: -----------------------------------------------------------------------------
:UPDATE_DISP_VARS
:: 1. Smart Packets
set "SP_DISP=ENABLED"
set "SP_SPACES=                              "
if "%SMART_PACKETS%"=="0" (
    set "SP_DISP=DISABLED"
    set "SP_SPACES=                             "
)

:: 2. Latency (1-255)
set "LAT_SPACES=                                    "
if defined LATENCY (
    if !LATENCY! GEQ 100 (
        set "LAT_SPACES=                                  "
    ) else if !LATENCY! GEQ 10 (
        set "LAT_SPACES=                                   "
    )
)

:: 3. Responsiveness (0-100%)
set "RESP_SPACES=                                   "
if defined RESPONSIVENESS (
    if !RESPONSIVENESS! EQU 100 (
        set "RESP_SPACES=                                 "
    ) else if !RESPONSIVENESS! GEQ 10 (
        set "RESP_SPACES=                                  "
    )
)

:: 4. TCP Auto-Tuning
set "TUNING_DISP=Normal"
set "TUNE_SPACES=                               "
if "%TUNING%"=="restricted" (
    set "TUNING_DISP=Restricted"
    set "TUNE_SPACES=                           "
)
if "%TUNING%"=="highlyrestricted" (
    set "TUNING_DISP=Highly Restricted"
    set "TUNE_SPACES=                    "
)
if "%TUNING%"=="disabled" (
    set "TUNING_DISP=Disabled"
    set "TUNE_SPACES=                             "
)
if "%TUNING%"=="experimental" (
    set "TUNING_DISP=Experimental"
    set "TUNE_SPACES=                         "
)

:: 5. Connection Type
set "CONN_SPACES=                                "
if "%CONN_TYPE%"=="VDSL" set "CONN_SPACES=                                 "
if "%CONN_TYPE%"=="ADSL" set "CONN_SPACES=                                 "

:: 6. Stability Mode
set "STAB_DISP=ENABLED"
set "STAB_SPACES=                              "
if "%STABLE%"=="0" (
    set "STAB_DISP=DISABLED"
    set "STAB_SPACES=                             "
)

:: 7. Competitive Mode
set "COMP_DISP=ENABLED"
set "COMP_SPACES=                              "
if "%COMPETITIVE%"=="0" (
    set "COMP_DISP=DISABLED"
    set "COMP_SPACES=                             "
)

:: Advanced Page 1:
:: MTU
set "MTU_DISP=Auto (1500)"
set "MTU_SPACES=                      "
if "%MTU_AUTO%"=="0" (
    set "MTU_DISP=Manual !MTU_VAL!"
    set "MTU_SPACES=                      "
)

:: Packets Delay (0-100 ms)
set "PD_SPACES=                              "
if defined PACKET_DELAY (
    if !PACKET_DELAY! GEQ 100 (
        set "PD_SPACES=                            "
    ) else if !PACKET_DELAY! GEQ 10 (
        set "PD_SPACES=                             "
    )
)

:: Network Priority (DSCP 0-63)
set "NP_SPACES=                           "
if defined NET_PRIORITY (
    if !NET_PRIORITY! GEQ 10 (
        set "NP_SPACES=                          "
    )
)

:: Congestion Provider
set "CONG_DISP=!CONGESTION!"
set "CONG_SPACES=                          "
if "%CONGESTION%"=="CUBIC" set "CONG_SPACES=                            "
if "%CONGESTION%"=="CTCP" set "CONG_SPACES=                             "

:: Ghast Priority Mode
set "GHAST_PRIO_DISP=ENABLED"
set "GPRIO_SPACES=                          "
if "%GHAST_PRIORITY%"=="0" (
    set "GHAST_PRIO_DISP=DISABLED"
    set "GPRIO_SPACES=                         "
)

:: Power Saving
set "POW_SAVE_DISP=DISABLED"
set "PSAVE_SPACES=                         "
if "%POWER_SAVING%"=="1" (
    set "POW_SAVE_DISP=ENABLED"
    set "PSAVE_SPACES=                          "
)

:: Advanced Page 3:
:: Windows Startup
set "STARTUP_DISP=DISABLED"
set "STARTUP_SPACES=                         "
if "%STARTUP_APPLY%"=="1" (
    set "STARTUP_DISP=ENABLED"
    set "STARTUP_SPACES=                          "
)

:: System TCP/IP Tweaks
set "SYS_TWEAKS_DISP=ENABLED"
set "SYS_TWEAKS_SPACES=                          "
if "%SYSTEM_TWEAKS%"=="0" (
    set "SYS_TWEAKS_DISP=DISABLED"
    set "SYS_TWEAKS_SPACES=                         "
)

:: Hardware NIC Tweaks on Start
set "NIC_START_DISP=ENABLED"
set "NIC_START_SPACES=                          "
if "%NIC_TWEAKS_START%"=="0" (
    set "NIC_START_DISP=DISABLED"
    set "NIC_START_SPACES=                         "
)

:: Minecraft QoS Engine on Start
set "QOS_START_DISP=ENABLED"
set "QOS_START_SPACES=                          "
if "%QOS_ENGINE_START%"=="0" (
    set "QOS_START_DISP=DISABLED"
    set "QOS_START_SPACES=                         "
)

:: Advanced Page 4:
:: Theme Color
set "THEME_PAD=                                 "
if "%THEME_COLOR%"=="Red" set "THEME_PAD=                                 "
if "%THEME_COLOR%"=="Cyan" set "THEME_PAD=                                "
if "%THEME_COLOR%"=="Blue" set "THEME_PAD=                                "
if "%THEME_COLOR%"=="Green" set "THEME_PAD=                               "
if "%THEME_COLOR%"=="White" set "THEME_PAD=                               "
if "%THEME_COLOR%"=="Yellow" set "THEME_PAD=                              "
if "%THEME_COLOR%"=="Magenta" set "THEME_PAD=                             "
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
:: SETTING 2: LATENCY DIRECT INPUT
:: -----------------------------------------------------------------------------
:MENU_LATENCY
cls
call :PRINT_HEADER
set "LAT_PAD=                                                 "
if !LATENCY! GEQ 10 set "LAT_PAD=                                                "
if !LATENCY! GEQ 100 set "LAT_PAD=                                               "
echo     %THEME%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %WHITE%LATENCY                                                           %THEME%│%RESET%
echo     %THEME%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %WHITE%Current Value : %THEME%[%WHITE%!LATENCY!%THEME%]%WHITE%!LAT_PAD!%THEME%│%RESET%
echo     %THEME%│  %WHITE%Allowed Range : 1 - 255                                           %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %THEME%[%WHITE%B%THEME%] %WHITE%Back to Main Menu                                             %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
set "NEW_LAT="
set /p "NEW_LAT=    %THEME%> %WHITE%Enter Latency value (1-255): %RESET%"
if defined NEW_LAT set "NEW_LAT=!NEW_LAT: =!"
if /i "!NEW_LAT!"=="B" goto MAIN_MENU
if defined NEW_LAT (
    set "IS_NUM=1"
    for /f "delims=0123456789" %%A in ("!NEW_LAT!") do set "IS_NUM=0"
    if "!IS_NUM!"=="1" (
        if !NEW_LAT! GEQ 1 if !NEW_LAT! LEQ 255 (
            call :NOTIFY_RESTART_NEEDED
            set "LATENCY=!NEW_LAT!"
            call :SAVE_STATE
            goto MAIN_MENU
        )
    )
)
echo.
echo     %RED%[!] Invalid value. Please enter a number between 1 and 255.%RESET%
timeout /t 2 >nul
goto MENU_LATENCY

:: -----------------------------------------------------------------------------
:: SETTING 3: RESPONSIVENESS DIRECT INPUT
:: -----------------------------------------------------------------------------
:MENU_RESPONSIVENESS
cls
call :PRINT_HEADER
set "RESP_PAD=                                                "
if !RESPONSIVENESS! GEQ 10 set "RESP_PAD=                                               "
if !RESPONSIVENESS! EQU 100 set "RESP_PAD=                                              "
echo     %THEME%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %WHITE%RESPONSIVENESS                                                    %THEME%│%RESET%
echo     %THEME%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %WHITE%Current Value : %THEME%[%WHITE%!RESPONSIVENESS!%%%THEME%]%WHITE%!RESP_PAD!%THEME%│%RESET%
echo     %THEME%│  %WHITE%Allowed Range : 0 - 100                                           %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %THEME%[%WHITE%B%THEME%] %WHITE%Back to Main Menu                                             %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
set "NEW_RESP="
set /p "NEW_RESP=    %THEME%> %WHITE%Enter Responsiveness value (0-100): %RESET%"
if defined NEW_RESP set "NEW_RESP=!NEW_RESP: =!"
if /i "!NEW_RESP!"=="B" goto MAIN_MENU
if defined NEW_RESP (
    set "IS_NUM=1"
    for /f "delims=0123456789" %%A in ("!NEW_RESP!") do set "IS_NUM=0"
    if "!IS_NUM!"=="1" (
        if !NEW_RESP! GEQ 0 if !NEW_RESP! LEQ 100 (
            call :NOTIFY_RESTART_NEEDED
            set "RESPONSIVENESS=!NEW_RESP!"
            call :SAVE_STATE
            goto MAIN_MENU
        )
    )
)
echo.
echo     %RED%[!] Invalid value. Please enter a number between 0 and 100.%RESET%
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
call :UPDATE_DISP_VARS
cls
call :PRINT_HEADER
echo     %THEME%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %WHITE%ADVANCED SETTINGS                                      %THEME%Page 1 / 4 %THEME%│%RESET%
echo     %THEME%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %THEME%[%WHITE%1%THEME%] %WHITE%MTU Size                 : %THEME%[%WHITE%!MTU_DISP!%THEME%]!MTU_SPACES!%THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%2%THEME%] %WHITE%Packets Delay            : %THEME%[%WHITE%!PACKET_DELAY!ms%THEME%]!PD_SPACES!%THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%3%THEME%] %WHITE%Network Priority         : %THEME%[%WHITE%DSCP !NET_PRIORITY!%THEME%]!NP_SPACES!%THEME%│%RESET%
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
call :UPDATE_DISP_VARS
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
    call :NOTIFY_RESTART_NEEDED
    if "!STARTUP_APPLY!"=="1" (
        set "STARTUP_APPLY=0"
        reg delete "HKCU\Software\Microsoft\Windows\CurrentVersion\Run" /v "OpenGhast" /f >nul 2>&1
    ) else (
        set "STARTUP_APPLY=1"
        reg add "HKCU\Software\Microsoft\Windows\CurrentVersion\Run" /v "OpenGhast" /t REG_SZ /d ""%APP_DIR%\OpenGhast.bat" --startup" /f >nul 2>&1
    )
    call :SAVE_STATE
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
call :UPDATE_DISP_VARS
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
echo     [*] Restoring Windows network registry parameters...
if exist "%BACKUP_DIR%\pre_optimize_backup.reg" (
    reg import "%BACKUP_DIR%\pre_optimize_backup.reg" >nul 2>&1
)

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

echo     [*] Removing Minecraft QoS DSCP tagging policies and adapter power saving...
powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "Get-NetQosPolicy -Name 'MinecraftQoS*' -ErrorAction SilentlyContinue | Remove-NetQosPolicy -Confirm:$false; Get-NetAdapter -Physical -ErrorAction SilentlyContinue | ForEach-Object { Enable-NetAdapterPowerManagement -Name $_.Name -ErrorAction SilentlyContinue }" >nul 2>&1

echo     [*] Removing Windows startup entry...
reg delete "HKCU\Software\Microsoft\Windows\CurrentVersion\Run" /v "OpenGhast" /f >nul 2>&1

echo.
echo     %GREEN%[✔] Network configuration restored to stock Windows defaults.%RESET%
echo     %GREEN%[✔] Startup entries and background services removed.%RESET%
echo     %GREEN%[✔] OpenGhast successfully uninstalled.%RESET%
echo.
echo     %GRAY%Cleaning up application files and exiting in 3 seconds...%RESET%
(
    echo @echo off
    echo timeout /t 3 ^>nul
    echo rmdir /s /q "%APP_DIR%" ^>nul 2^>^&1
    echo exit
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
echo     %THEME%│  %THEME%[%WHITE%1%THEME%] %WHITE%Automatic (1500)                                              %THEME%│%RESET%
echo     %THEME%│  %THEME%[%WHITE%2%THEME%] %WHITE%Custom (576-1500)                                             %THEME%│%RESET%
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
    set "IS_NUM=1"
    for /f "delims=0123456789" %%A in ("!C_MTU!") do set "IS_NUM=0"
    if "!IS_NUM!"=="1" (
        if !C_MTU! GEQ 576 if !C_MTU! LEQ 1500 (
            call :NOTIFY_RESTART_NEEDED
            set "MTU_AUTO=0"
            set "MTU_VAL=!C_MTU!"
            call :SAVE_STATE
            goto MENU_ADV
        )
    )
    echo     %RED%[!] Invalid MTU value. Must be between 576 and 1500.%RESET%
    timeout /t 2 >nul
    goto MENU_ADV_MTU
)
if /i "%MTU_CHOICE%"=="B" goto MENU_ADV
goto MENU_ADV_MTU

:: -----------------------------------------------------------------------------
:: SUB-MENU: PACKETS DELAY
:: -----------------------------------------------------------------------------
:MENU_ADV_DELAY
cls
call :PRINT_HEADER
set "PD_P=                                               "
if !PACKET_DELAY! GEQ 10 set "PD_P=                                              "
if !PACKET_DELAY! GEQ 100 set "PD_P=                                             "
echo     %THEME%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %WHITE%PACKETS DELAY                                                     %THEME%│%RESET%
echo     %THEME%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %WHITE%Current Value : %THEME%[%WHITE%!PACKET_DELAY!ms%THEME%]%WHITE%!PD_P!%THEME%│%RESET%
echo     %THEME%│  %WHITE%Allowed Range : 0 - 100 ms                                        %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %THEME%[%WHITE%B%THEME%] %WHITE%Back to Advanced Settings                                     %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
set "NEW_PD="
set /p "NEW_PD=    %THEME%> %WHITE%Enter Delay in ms (0-100): %RESET%"
if defined NEW_PD set "NEW_PD=!NEW_PD: =!"
if /i "!NEW_PD!"=="B" goto MENU_ADV
if defined NEW_PD (
    set "IS_NUM=1"
    for /f "delims=0123456789" %%A in ("!NEW_PD!") do set "IS_NUM=0"
    if "!IS_NUM!"=="1" (
        if !NEW_PD! GEQ 0 if !NEW_PD! LEQ 100 (
            call :NOTIFY_RESTART_NEEDED
            set "PACKET_DELAY=!NEW_PD!"
            call :SAVE_STATE
            goto MENU_ADV
        )
    )
)
echo.
echo     %RED%[!] Invalid value. Enter 0 to 100 ms.%RESET%
timeout /t 2 >nul
goto MENU_ADV_DELAY

:: -----------------------------------------------------------------------------
:: SUB-MENU: NETWORK PRIORITY (DSCP 0-63)
:: -----------------------------------------------------------------------------
:MENU_ADV_PRIORITY
cls
call :PRINT_HEADER
set "NP_P=                                            "
if !NET_PRIORITY! GEQ 10 set "NP_P=                                           "
echo     %THEME%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %WHITE%NETWORK PRIORITY                                                  %THEME%│%RESET%
echo     %THEME%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %WHITE%Current Value : %THEME%[%WHITE%DSCP !NET_PRIORITY!%THEME%]%WHITE%!NP_P!%THEME%│%RESET%
echo     %THEME%│  %WHITE%Allowed Range : 0 - 63 DSCP                                       %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %THEME%[%WHITE%B%THEME%] %WHITE%Back to Advanced Settings                                     %THEME%│%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
if defined ADV_TEST exit /b 0
set "NEW_NP="
set /p "NEW_NP=    %THEME%> %WHITE%Enter DSCP Value (0-63): %RESET%"
if defined NEW_NP set "NEW_NP=!NEW_NP: =!"
if /i "!NEW_NP!"=="B" goto MENU_ADV
if defined NEW_NP (
    set "IS_NUM=1"
    for /f "delims=0123456789" %%A in ("!NEW_NP!") do set "IS_NUM=0"
    if "!IS_NUM!"=="1" (
        if !NEW_NP! GEQ 0 if !NEW_NP! LEQ 63 (
            call :NOTIFY_RESTART_NEEDED
            set "NET_PRIORITY=!NEW_NP!"
            call :SAVE_STATE
            goto MENU_ADV
        )
    )
)
echo.
echo     %RED%[!] Invalid value. Enter 0 to 63 DSCP.%RESET%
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
echo     %THEME%│  %THEME%[%WHITE%4%THEME%] %WHITE%CTCP                                                          %THEME%│%RESET%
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
    set "CONGESTION=CTCP"
    call :SAVE_STATE
    goto MENU_ADV
)
if /i "%CONG_CHOICE%"=="B" goto MENU_ADV
goto MENU_CONGESTION

:: -----------------------------------------------------------------------------
:: PRESETS SUBSYSTEM: INITIALIZATION, CREATION, LOADING, SHARING
:: -----------------------------------------------------------------------------
:INIT_DEFAULT_PRESETS
if not exist "%PRESETS_DIR%" mkdir "%PRESETS_DIR%" >nul 2>&1
if not exist "%PRESETS_DIR%\Responsive (Fastest).ini" (
    (
        echo SMART_PACKETS=1
        echo LATENCY=1
        echo RESPONSIVENESS=100
        echo TUNING=disabled
        echo CONN_TYPE=Fiber
        echo STABLE=0
        echo COMPETITIVE=1
        echo STATUS=STOPPED
        echo MTU_AUTO=1
        echo MTU_VAL=1500
        echo PACKET_DELAY=0
        echo NET_PRIORITY=63
        echo CONGESTION=NewReno
        echo GHAST_PRIORITY=1
        echo POWER_SAVING=1
        echo STARTUP_APPLY=1
        echo SYSTEM_TWEAKS=1
        echo NIC_TWEAKS_START=1
        echo QOS_ENGINE_START=1
        echo THEME_COLOR=Red
    ) > "%PRESETS_DIR%\Responsive (Fastest).ini"
    call :EXPORT_PRESET_JSON "Responsive (Fastest)"
)
if not exist "%PRESETS_DIR%\Balanced.ini" (
    (
        echo SMART_PACKETS=1
        echo LATENCY=128
        echo RESPONSIVENESS=50
        echo TUNING=normal
        echo CONN_TYPE=Fiber
        echo STABLE=1
        echo COMPETITIVE=1
        echo STATUS=STOPPED
        echo MTU_AUTO=1
        echo MTU_VAL=1500
        echo PACKET_DELAY=3
        echo NET_PRIORITY=50
        echo CONGESTION=CUBIC
        echo GHAST_PRIORITY=1
        echo POWER_SAVING=1
        echo STARTUP_APPLY=1
        echo SYSTEM_TWEAKS=1
        echo NIC_TWEAKS_START=1
        echo QOS_ENGINE_START=1
        echo THEME_COLOR=Red
    ) > "%PRESETS_DIR%\Balanced.ini"
    call :EXPORT_PRESET_JSON "Balanced"
)
if not exist "%PRESETS_DIR%\Delayed (Slowest).ini" (
    (
        echo SMART_PACKETS=1
        echo LATENCY=255
        echo RESPONSIVENESS=0
        echo TUNING=restricted
        echo CONN_TYPE=VDSL
        echo STABLE=1
        echo COMPETITIVE=0
        echo STATUS=STOPPED
        echo MTU_AUTO=1
        echo MTU_VAL=1500
        echo PACKET_DELAY=6
        echo NET_PRIORITY=10
        echo CONGESTION=CUBIC
        echo GHAST_PRIORITY=0
        echo POWER_SAVING=0
        echo STARTUP_APPLY=1
        echo SYSTEM_TWEAKS=1
        echo NIC_TWEAKS_START=1
        echo QOS_ENGINE_START=1
        echo THEME_COLOR=Red
    ) > "%PRESETS_DIR%\Delayed (Slowest).ini"
    call :EXPORT_PRESET_JSON "Delayed (Slowest)"
)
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
for %%F in ("%PRESETS_DIR%\*.ini") do (
    set /a P_COUNT+=1
    set "P_FILE_!P_COUNT!=%%~nF"
    call :PAD_LINE_68 "  [!P_COUNT!] %%~nF"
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
if defined LOAD_PICK (
    if defined P_FILE_!LOAD_PICK! (
        set "CHOSEN_NAME=!P_FILE_%LOAD_PICK%!"
        call :DO_LOAD_PRESET "%PRESETS_DIR%\!CHOSEN_NAME!.ini"
        goto MENU_PRESETS
    )
)
goto LOAD_SAVED_PRESET

:DO_LOAD_PRESET
for /f "usebackq tokens=1,2 delims==" %%A in ("%~1") do (
    set "%%A=%%B"
)
call :NOTIFY_RESTART_NEEDED
call :SAVE_STATE
call :UPDATE_DISP_VARS
echo.
echo     %GREEN%[✔] Preset '%~n1' loaded successfully!%RESET%
timeout /t 2 >nul
exit /b

:CREATE_PRESET
cls
call :PRINT_HEADER
echo     %THEME%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %WHITE%CREATE PRESET                                                     %THEME%│%RESET%
echo     %THEME%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %THEME%│                                                                    │%RESET%
echo     %THEME%│  %WHITE%Save current settings into a preset file.                         %THEME%│%RESET%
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

copy /y "%CONFIG_FILE%" "%PRESETS_DIR%\!NEW_PRE_NAME!.ini" >nul 2>&1
call :EXPORT_PRESET_JSON "!NEW_PRE_NAME!"

echo.
echo     %GREEN%[✔] Preset '!NEW_PRE_NAME!' created successfully!%RESET%
echo     %GRAY%Saved to: %PRESETS_DIR%\!NEW_PRE_NAME!.ini ^& .json%RESET%
timeout /t 2 >nul
goto MENU_PRESETS

:EXPORT_PRESET_JSON
(
    echo {
    echo   "id": 1,
    echo   "name": "%~1",
    echo   "config": {
    if "!SMART_PACKETS!"=="1" (echo     "smartPackets": true,) else (echo     "smartPackets": false,)
    echo     "latency": !LATENCY!,
    echo     "responsiveness": !RESPONSIVENESS!,
    echo     "tuning": "!TUNING!",
    echo     "packetsDelay": !PACKET_DELAY!,
    echo     "networkPriority": !NET_PRIORITY!,
    echo     "congestionProvider": "!CONGESTION!",
    if "!GHAST_PRIORITY!"=="1" (echo     "ghastPriorityMode": true,) else (echo     "ghastPriorityMode": false,)
    if "!POWER_SAVING!"=="1" (echo     "networkPowerSaving": true,) else (echo     "networkPowerSaving": false,)
    echo     "mtu": !MTU_VAL!
    echo   }
    echo }
) > "%PRESETS_DIR%\%~1.json"
exit /b

:OPEN_PRESETS_FOLDER
if not exist "%PRESETS_DIR%" mkdir "%PRESETS_DIR%" >nul 2>&1
start "" explorer.exe "%PRESETS_DIR%"
goto MENU_PRESETS

:PAD_LINE_68
set "PL_TEXT=%~1"
set "PL_SPACES=                                                                    "
set "PL_TMP=!PL_TEXT!"
:PL_LOOP
if defined PL_TMP (
    set "PL_SPACES=!PL_SPACES:~1!"
    set "PL_TMP=!PL_TMP:~1!"
    goto PL_LOOP
)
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
:: 1. Automated Safety Registry Backup Snapshot
if not exist "%BACKUP_DIR%\pre_optimize_backup.reg" (
    echo     [*] Generating pre-optimization registry backup...
    reg export "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" "%BACKUP_DIR%\pre_optimize_backup.reg" /y >nul 2>&1
)

:: 2. System TCP/IP Stack Global Tweaks
if "%SYSTEM_TWEAKS%"=="1" (
    echo     [*] Configuring Windows TCP/IP global parameters...
    netsh int tcp set global autotuninglevel=%TUNING% >nul 2>&1
    netsh int tcp set global ecncapability=enabled >nul 2>&1
    netsh int tcp set global timestamps=disabled >nul 2>&1
    netsh int tcp set global rss=enabled >nul 2>&1
    netsh int tcp set global rsc=enabled >nul 2>&1
    netsh int tcp set global nonsackrttresiliency=disabled >nul 2>&1
    netsh int tcp set global initialrto=2000 >nul 2>&1
    netsh int tcp set heuristics disabled >nul 2>&1
)

:: 3. Smart Packets Latency and ACK Thresholds
if "%SMART_PACKETS%"=="1" (
    echo     [*] Initializing Smart Packets engine...
    for /f "tokens=*" %%k in ('reg query "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces" 2^>nul') do (
        reg add "%%k" /v "TcpAckFrequency" /t REG_DWORD /d %LATENCY% /f >nul 2>&1
        reg add "%%k" /v "TCPNoDelay" /t REG_DWORD /d 1 /f >nul 2>&1
        reg add "%%k" /v "TcpDelAckTicks" /t REG_DWORD /d %PACKET_DELAY% /f >nul 2>&1
    )
)

:: 4. Multimedia & Responsiveness Tuning
echo     [*] Tuning system latency and responsiveness thresholds...
reg add "HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile" /v "NetworkThrottlingIndex" /t REG_DWORD /d 4294967295 /f >nul 2>&1
reg add "HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile" /v "SystemResponsiveness" /t REG_DWORD /d %RESPONSIVENESS% /f >nul 2>&1

:: 5. MTU Configuration
if "%MTU_AUTO%"=="0" (
    for /f "tokens=4,5 delims= " %%a in ('netsh int ipv4 show subinterfaces 2^>nul ^| findstr /v "---"') do (
        if not "%%b"=="" (
            netsh int ipv4 set subinterface "%%b" mtu=%MTU_VAL% store=persistent >nul 2>&1
        )
    )
)

:: 6. Congestion Provider
if not "%CONGESTION%"=="Default" (
    netsh int tcp set supplemental template=internet congestionprovider=%CONGESTION% >nul 2>&1
    netsh int tcp set supplemental template=datacenter congestionprovider=%CONGESTION% >nul 2>&1
    netsh int tcp set supplemental template=compat congestionprovider=%CONGESTION% >nul 2>&1
)

:: 7. Competitive & Ghast Priority Modes (QoS Engine & BITS Throttle)
if "%QOS_ENGINE_START%"=="1" (
    echo     [*] Applying Minecraft high priority process and QoS profiles...
    powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "Get-NetQosPolicy -Name 'MinecraftQoS*' -ErrorAction SilentlyContinue | Remove-NetQosPolicy -Confirm:$false; if ('%COMPETITIVE%' -eq '1') { New-NetQosPolicy -Name 'MinecraftQoS_JavaW' -AppPathNameMatchCondition 'javaw.exe' -DSCPAction %NET_PRIORITY% -NetworkProfile All -Confirm:$false; New-NetQosPolicy -Name 'MinecraftQoS_Java' -AppPathNameMatchCondition 'java.exe' -DSCPAction %NET_PRIORITY% -NetworkProfile All -Confirm:$false; New-NetQosPolicy -Name 'MinecraftQoS_Bedrock' -AppPathNameMatchCondition 'Minecraft.Windows.exe' -DSCPAction %NET_PRIORITY% -NetworkProfile All -Confirm:$false }" >nul 2>&1
)

if "%GHAST_PRIORITY%"=="1" (
    powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "Get-Process -Name 'javaw','java','Minecraft.Windows' -ErrorAction SilentlyContinue | ForEach-Object { $_.PriorityClass = [System.Diagnostics.ProcessPriorityClass]::High }; try { $svc = Get-CimInstance Win32_Service -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq 'BITS' }; if ($svc -and $svc.ProcessId -gt 0) { $p = Get-Process -Id $svc.ProcessId -ErrorAction SilentlyContinue; if ($p) { $p.PriorityClass = [System.Diagnostics.ProcessPriorityClass]::BelowNormal } } } catch {}" >nul 2>&1
)

:: 8. Connection Profile Parameters
if "%CONN_TYPE%"=="Fiber" (
    reg add "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" /v "TcpInitialRTT" /t REG_DWORD /d 2000 /f >nul 2>&1
    reg add "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" /v "TcpMaxDataRetransmissions" /t REG_DWORD /d 3 /f >nul 2>&1
) else if "%CONN_TYPE%"=="VDSL" (
    reg add "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" /v "TcpInitialRTT" /t REG_DWORD /d 3000 /f >nul 2>&1
    reg add "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" /v "TcpMaxDataRetransmissions" /t REG_DWORD /d 5 /f >nul 2>&1
) else if "%CONN_TYPE%"=="ADSL" (
    reg add "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" /v "TcpInitialRTT" /t REG_DWORD /d 4000 /f >nul 2>&1
    reg add "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" /v "TcpMaxDataRetransmissions" /t REG_DWORD /d 7 /f >nul 2>&1
)

:: 9. Stability Engine Parameters
if "%STABLE%"=="1" (
    echo     [*] Applying core TCP/IP stack optimizations...
    reg add "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" /v "DefaultTTL" /t REG_DWORD /d 64 /f >nul 2>&1
    reg add "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" /v "EnableDCA" /t REG_DWORD /d 1 /f >nul 2>&1
    reg add "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" /v "EnableWscale" /t REG_DWORD /d 1 /f >nul 2>&1
)

:: 10. Hardware NIC Tweaks & Adapter Optimization
if "%NIC_TWEAKS_START%"=="1" (
    echo     [*] Optimizing physical network adapters and MSI affinity...
    powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "Get-NetAdapter -Physical -ErrorAction SilentlyContinue | ForEach-Object { netsh int ip set interface $_.Name routerdiscovery=disabled forcearpnd=enabled; netsh int ipv4 set subinterface $_.Name dynamicportrange=49152 numberofports=16384; if ('%POWER_SAVING%' -eq '0') { Disable-NetAdapterPowerManagement -Name $_.Name -ErrorAction SilentlyContinue } }" >nul 2>&1
    if "%POWER_SAVING%"=="0" (
        for /f "tokens=*" %%k in ('reg query "HKLM\SYSTEM\CurrentControlSet\Control\Class\{4d36e972-e325-11ce-bfc1-08002be10318}" /s /f "*EEE" 2^>nul ^| findstr "HKEY_"') do (
            reg add "%%k" /v "*EEE" /t REG_SZ /d "0" /f >nul 2>&1
            reg add "%%k" /v "*GreenEthernet" /t REG_SZ /d "0" /f >nul 2>&1
            reg add "%%k" /v "*PowerSavingMode" /t REG_SZ /d "0" /f >nul 2>&1
            reg add "%%k" /v "*GigabitLite" /t REG_SZ /d "0" /f >nul 2>&1
        )
    )
)
exit /b

:: -----------------------------------------------------------------------------
:: CORE OPTIMIZER ENGINE (RESTORE / STOP SERVICES)
:: -----------------------------------------------------------------------------
:: -----------------------------------------------------------------------------
:: CORE OPTIMIZER ENGINE (RESTART SERVICES)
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
echo     [*] Restoring Windows network stack registry parameters...
if exist "%BACKUP_DIR%\pre_optimize_backup.reg" (
    reg import "%BACKUP_DIR%\pre_optimize_backup.reg" >nul 2>&1
) else (
    for /f "tokens=*" %%k in ('reg query "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces" 2^>nul') do (
        reg delete "%%k" /v "TcpAckFrequency" /f >nul 2>&1
        reg delete "%%k" /v "TCPNoDelay" /f >nul 2>&1
        reg delete "%%k" /v "TcpDelAckTicks" /f >nul 2>&1
    )
    reg delete "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" /v "DefaultTTL" /f >nul 2>&1
    reg delete "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" /v "EnableDCA" /f >nul 2>&1
    reg delete "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" /v "EnableWscale" /f >nul 2>&1
    reg delete "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" /v "TcpInitialRTT" /f >nul 2>&1
    reg delete "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" /v "TcpMaxDataRetransmissions" /f >nul 2>&1
    reg add "HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile" /v "NetworkThrottlingIndex" /t REG_DWORD /d 10 /f >nul 2>&1
    reg add "HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile" /v "SystemResponsiveness" /t REG_DWORD /d 20 /f >nul 2>&1
)

echo     [*] Resetting netsh TCP/IP parameters to Windows defaults...
netsh int tcp set global autotuninglevel=normal >nul 2>&1
netsh int tcp set global ecncapability=disabled >nul 2>&1
netsh int tcp set global timestamps=disabled >nul 2>&1
netsh int tcp set global rss=enabled >nul 2>&1
netsh int tcp set global rsc=enabled >nul 2>&1
netsh int tcp set global nonsackrttresiliency=disabled >nul 2>&1
netsh int tcp set global initialrto=3000 >nul 2>&1
netsh int tcp set heuristics enabled >nul 2>&1

echo     [*] Removing Minecraft QoS DSCP tagging policies and restoring power settings...
powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "Get-NetQosPolicy -Name 'MinecraftQoS*' -ErrorAction SilentlyContinue | Remove-NetQosPolicy -Confirm:$false; Get-NetAdapter -Physical -ErrorAction SilentlyContinue | ForEach-Object { Enable-NetAdapterPowerManagement -Name $_.Name -ErrorAction SilentlyContinue }" >nul 2>&1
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
set "BK_TIME=%DATE:~-4%%DATE:~4,2%%DATE:~7,2%_%TIME:~0,2%%TIME:~3,2%%TIME:~6,2%"
set "BK_TIME=%BK_TIME: =0%"
set "SNAP_FILE=%BACKUP_DIR%\snapshot_%BK_TIME%.reg"
reg export "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" "%SNAP_FILE%" /y >nul 2>&1
copy /y "%CONFIG_FILE%" "%BACKUP_DIR%\config_%BK_TIME%.ini" >nul 2>&1
echo     %GREEN%[✔] Backup successfully created at:%RESET%
echo         %WHITE%%SNAP_FILE%%RESET%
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
if exist "%BACKUP_DIR%\pre_optimize_backup.reg" (
    echo     [*] Restoring pre-optimization snapshot...
    reg import "%BACKUP_DIR%\pre_optimize_backup.reg" >nul 2>&1
    echo     %GREEN%[✔] Registry state successfully restored.%RESET%
) else (
    echo     %YELLOW%[!] No automatic pre-optimization snapshot was found.%RESET%
)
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
:: SAVE STATE TO CONFIG.INI
:: -----------------------------------------------------------------------------
:SAVE_STATE
(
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
set "DISC_CHOICE="
set /p "DISC_CHOICE=    %THEME%> %WHITE%Select [Y/N]: %RESET%"
if defined DISC_CHOICE set "DISC_CHOICE=!DISC_CHOICE: =!"
if /i "!DISC_CHOICE!"=="Y" (
    echo agreed > "%DISCLAIMER_FILE%"
    goto CHECK_UPDATE
)
exit /b 0
