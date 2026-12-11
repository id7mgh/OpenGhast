@echo off
setlocal enabledelayedexpansion

:: =============================================================================
::  OpenGhast - Low-Latency Network Engine & Windows Gaming Optimizer
:: =============================================================================

:: 1. Force UTF-8 Code Page for clean Unicode Box Rendering
chcp 65001 >nul 2>&1

:: 2. Force 80 Columns x 30 Lines Display Window
mode con: cols=80 lines=30 >nul 2>&1

:: 3. Initialize ANSI Escape Sequences
for /f %%a in ('echo prompt $E^|cmd') do set "ESC=%%a"
set "RED=!ESC![38;5;196m"
set "WHITE=!ESC![38;5;255m"
set "GRAY=!ESC![38;5;244m"
set "GREEN=!ESC![38;5;46m"
set "YELLOW=!ESC![38;5;226m"
set "RESET=!ESC![0m"

:: 4. Storage Paths (%APPDATA%\OpenGhast by default, or alongside script if config.ini exists)
set "APP_DIR=%APPDATA%\OpenGhast"
if exist "%~dp0config.ini" set "APP_DIR=%~dp0"
if "%APP_DIR:~-1%"=="\" set "APP_DIR=%APP_DIR:~0,-1%"
set "CONFIG_FILE=%APP_DIR%\config.ini"
set "BACKUP_DIR=%APP_DIR%\Backups"
set "DISCLAIMER_FILE=%APP_DIR%\.agreed"
set "LOCAL_VER=1.0"

title OpenGhast %LOCAL_VER%

if not exist "%APP_DIR%" mkdir "%APP_DIR%" >nul 2>&1
if not exist "%BACKUP_DIR%" mkdir "%BACKUP_DIR%" >nul 2>&1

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
if "%~1"=="--startup" (
    goto SILENT_START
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
    for /f "tokens=2 delims=:," %%V in ('curl.exe -s --max-time 4 "https://api.github.com/repos/id7mgh/OpenGhast/releases/latest" 2^>nul ^| findstr /i "tag_name"') do (
        set "REMOTE_VER=%%V"
    )
)

if defined REMOTE_VER (
    set "REMOTE_VER=!REMOTE_VER: =!"
    set "REMOTE_VER=!REMOTE_VER:"=!"
    set "REMOTE_VER=!REMOTE_VER:,=!"
    if /i "!REMOTE_VER:~0,1!"=="V" set "REMOTE_VER=!REMOTE_VER:~1!"
    if /i "!REMOTE_VER:~0,1!"=="v" set "REMOTE_VER=!REMOTE_VER:~1!"
    echo !REMOTE_VER! | findstr /i "404 Not Found null" >nul 2>&1
    if errorlevel 1 (
        if not "!REMOTE_VER!"=="" if not "!REMOTE_VER!"=="!LOCAL_VER!" (
            goto PROMPT_UPDATE
        )
    )
)
goto INIT_CONFIG

:PROMPT_UPDATE
cls
echo.
echo.
echo.
call :PRINT_GHAST_FACE
set "UP_SPACES=                                                                    "
set "UP_TMP=  UPDATE AVAILABLE: !LOCAL_VER!  ──> !REMOTE_VER!"
:PAD_LOOP_UP
if defined UP_TMP (
    set "UP_SPACES=!UP_SPACES:~1!"
    set "UP_TMP=!UP_TMP:~1!"
    goto PAD_LOOP_UP
)
echo     %RED%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%│  %WHITE%UPDATE AVAILABLE: %RED%!LOCAL_VER!%WHITE%  ──^> %GREEN%!REMOTE_VER!%WHITE%!UP_SPACES!%RED%│%RESET%
echo     %RED%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%│  %WHITE%A newer version of OpenGhast is ready to install from GitHub.     %RED%│%RESET%
echo     %RED%│  %WHITE%Would you like to download and install this update now?           %RED%│%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%│  %RED%[%WHITE%Y%RED%] %WHITE%Download ^& Update Now             %RED%[%WHITE%N%RED%] %WHITE%Skip and Continue       %RED%│%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
set "UP_CHOICE="
set /p "UP_CHOICE=    %RED%> %WHITE%Select [Y/N]: %RESET%"
if defined UP_CHOICE set "UP_CHOICE=!UP_CHOICE: =!"
if /i "!UP_CHOICE!"=="Y" goto PERFORM_UPDATE
goto INIT_CONFIG

:PERFORM_UPDATE
cls
echo.
echo.
echo.
call :PRINT_GHAST_FACE
echo     %WHITE%Downloading latest OpenGhast release...%RESET%
set "NEW_BAT=%TEMP%\OpenGhast_New.bat"
if exist "%NEW_BAT%" del "%NEW_BAT%" >nul 2>&1

:: Try downloading from GitHub Releases first
curl.exe -s -L --max-time 15 "https://github.com/id7mgh/OpenGhast/releases/latest/download/OpenGhast.bat" -o "%NEW_BAT%"

:: Fallback to raw repository main branch if release download failed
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
        echo STARTUP_APPLY=0
        echo SYSTEM_TWEAKS=1
        echo NIC_TWEAKS_START=1
        echo QOS_ENGINE_START=1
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
if "%STARTUP_APPLY%"=="" set "STARTUP_APPLY=0"
if "%SYSTEM_TWEAKS%"=="" set "SYSTEM_TWEAKS=1"
if "%NIC_TWEAKS_START%"=="" set "NIC_TWEAKS_START=1"
if "%QOS_ENGINE_START%"=="" set "QOS_ENGINE_START=1"

if "%ADV_TEST%"=="1" goto MENU_ADV
if "%ADV_TEST%"=="2" goto MENU_ADV_P2
if "%ADV_TEST%"=="3" goto MENU_ADV_P3
if "%ADV_TEST%"=="priority" goto MENU_ADV_PRIORITY

:MAIN_MENU
call :UPDATE_DISP_VARS
cls
call :PRINT_HEADER
echo     %RED%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%│  %RED%[%WHITE%1%RED%] %WHITE%Smart Packets        : %RED%[%WHITE%!SP_DISP!%RED%]!SP_SPACES!%RED%│%RESET%
echo     %RED%│  %RED%[%WHITE%2%RED%] %WHITE%Latency              : %RED%[%WHITE%!LATENCY!%RED%]!LAT_SPACES!%RED%│%RESET%
echo     %RED%│  %RED%[%WHITE%3%RED%] %WHITE%Responsiveness       : %RED%[%WHITE%!RESPONSIVENESS!%%%RED%]!RESP_SPACES!%RED%│%RESET%
echo     %RED%│  %RED%[%WHITE%4%RED%] %WHITE%TCP Auto-Tuning      : %RED%[%WHITE%!TUNING_DISP!%RED%]!TUNE_SPACES!%RED%│%RESET%
echo     %RED%│  %RED%[%WHITE%5%RED%] %WHITE%Connection Type      : %RED%[%WHITE%!CONN_TYPE!%RED%]!CONN_SPACES!%RED%│%RESET%
echo     %RED%│  %RED%[%WHITE%6%RED%] %WHITE%Stability Mode       : %RED%[%WHITE%!STAB_DISP!%RED%]!STAB_SPACES!%RED%│%RESET%
echo     %RED%│  %RED%[%WHITE%7%RED%] %WHITE%Competitive Mode     : %RED%[%WHITE%!COMP_DISP!%RED%]!COMP_SPACES!%RED%│%RESET%
echo     %RED%│  %RED%[%WHITE%8%RED%] %WHITE%Advanced Settings                                             %RED%│%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %RED%│                                                                    │%RESET%
if "%STATUS%"=="RUNNING" (
echo     %RED%│  %RED%[%WHITE%S%RED%] %WHITE%Stop Services        : %RED%[%WHITE%Running%RED%]                              %RED%│%RESET%
) else (
echo     %RED%│  %RED%[%WHITE%S%RED%] %WHITE%Start Services       : %RED%[%WHITE%Stopped%RED%]                              %RED%│%RESET%
)
echo     %RED%│                                                                    │%RESET%
echo     %RED%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
set "CHOICE="
set /p "CHOICE=    %RED%> %WHITE%Select an option: %RESET%"
if defined CHOICE set "CHOICE=!CHOICE: =!"

if "%CHOICE%"=="1" goto TOGGLE_SMART_PACKETS
if "%CHOICE%"=="2" goto MENU_LATENCY
if "%CHOICE%"=="3" goto MENU_RESPONSIVENESS
if "%CHOICE%"=="4" goto MENU_TUNING
if "%CHOICE%"=="5" goto MENU_CONN_TYPE
if "%CHOICE%"=="6" goto TOGGLE_STABILITY
if "%CHOICE%"=="7" goto TOGGLE_COMPETITIVE
if "%CHOICE%"=="8" goto MENU_ADV
if /i "%CHOICE%"=="S" (
    if "!STATUS!"=="RUNNING" (
        goto STOP_OPTIMIZER
    ) else (
        goto START_OPTIMIZER
    )
)
if /i "%CHOICE%"=="X" exit /b 0
if /i "%CHOICE%"=="Q" exit /b 0
if /i "%CHOICE%"=="EXIT" exit /b 0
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
exit /b

:: -----------------------------------------------------------------------------
:: SETTING 1: SMART PACKETS TOGGLE
:: -----------------------------------------------------------------------------
:TOGGLE_SMART_PACKETS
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
set "LAT_PAD=                                               "
if !LATENCY! GEQ 10 set "LAT_PAD=                                              "
if !LATENCY! GEQ 100 set "LAT_PAD=                                             "
echo     %RED%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%│  %WHITE%LATENCY                                                          %RED%│%RESET%
echo     %RED%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%│  %WHITE%Current Value : %RED%[%WHITE%!LATENCY!%RED%]%WHITE%!LAT_PAD!%RED%│%RESET%
echo     %RED%│  %WHITE%Allowed Range : 1 - 255                                           %RED%│%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%│  %RED%[%WHITE%B%RED%] %WHITE%Back to Main Menu                                             %RED%│%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
set "NEW_LAT="
set /p "NEW_LAT=    %RED%> %WHITE%Enter Latency value (1-255): %RESET%"
if defined NEW_LAT set "NEW_LAT=!NEW_LAT: =!"
if /i "!NEW_LAT!"=="B" goto MAIN_MENU
if defined NEW_LAT (
    set "IS_NUM=1"
    for /f "delims=0123456789" %%A in ("!NEW_LAT!") do set "IS_NUM=0"
    if "!IS_NUM!"=="1" (
        if !NEW_LAT! GEQ 1 if !NEW_LAT! LEQ 255 (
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
set "RESP_PAD=                                              "
if !RESPONSIVENESS! GEQ 10 set "RESP_PAD=                                             "
if !RESPONSIVENESS! EQU 100 set "RESP_PAD=                                            "
echo     %RED%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%│  %WHITE%RESPONSIVENESS                                                   %RED%│%RESET%
echo     %RED%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%│  %WHITE%Current Value : %RED%[%WHITE%!RESPONSIVENESS!%%%RED%]%WHITE%!RESP_PAD!%RED%│%RESET%
echo     %RED%│  %WHITE%Allowed Range : 0 - 100                                           %RED%│%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%│  %RED%[%WHITE%B%RED%] %WHITE%Back to Main Menu                                             %RED%│%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
set "NEW_RESP="
set /p "NEW_RESP=    %RED%> %WHITE%Enter Responsiveness value (0-100): %RESET%"
if defined NEW_RESP set "NEW_RESP=!NEW_RESP: =!"
if /i "!NEW_RESP!"=="B" goto MAIN_MENU
if defined NEW_RESP (
    set "IS_NUM=1"
    for /f "delims=0123456789" %%A in ("!NEW_RESP!") do set "IS_NUM=0"
    if "!IS_NUM!"=="1" (
        if !NEW_RESP! GEQ 0 if !NEW_RESP! LEQ 100 (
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
echo     %RED%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%│  %WHITE%TCP AUTO-TUNING                                                   %RED%│%RESET%
echo     %RED%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%│  %RED%[%WHITE%1%RED%] %WHITE%Normal                                                        %RED%│%RESET%
echo     %RED%│  %RED%[%WHITE%2%RED%] %WHITE%Restricted                                                    %RED%│%RESET%
echo     %RED%│  %RED%[%WHITE%3%RED%] %WHITE%Highly Restricted                                             %RED%│%RESET%
echo     %RED%│  %RED%[%WHITE%4%RED%] %WHITE%Disabled                                                      %RED%│%RESET%
echo     %RED%│  %RED%[%WHITE%5%RED%] %WHITE%Experimental                                                  %RED%│%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%│  %RED%[%WHITE%B%RED%] %WHITE%Back to Main Menu                                             %RED%│%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
set "T_CHOICE="
set /p "T_CHOICE=    %RED%> %WHITE%Select Auto-Tuning Level: %RESET%"
if defined T_CHOICE set "T_CHOICE=!T_CHOICE: =!"

if "%T_CHOICE%"=="1" (
    set "TUNING=normal"
    call :SAVE_STATE
    goto MAIN_MENU
)
if "%T_CHOICE%"=="2" (
    set "TUNING=restricted"
    call :SAVE_STATE
    goto MAIN_MENU
)
if "%T_CHOICE%"=="3" (
    set "TUNING=highlyrestricted"
    call :SAVE_STATE
    goto MAIN_MENU
)
if "%T_CHOICE%"=="4" (
    set "TUNING=disabled"
    call :SAVE_STATE
    goto MAIN_MENU
)
if "%T_CHOICE%"=="5" (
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
echo     %RED%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%│  %WHITE%CONNECTION TYPE                                                   %RED%│%RESET%
echo     %RED%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%│  %RED%[%WHITE%1%RED%] %WHITE%Fiber                                                         %RED%│%RESET%
echo     %RED%│  %RED%[%WHITE%2%RED%] %WHITE%VDSL                                                          %RED%│%RESET%
echo     %RED%│  %RED%[%WHITE%3%RED%] %WHITE%ADSL                                                          %RED%│%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%│  %RED%[%WHITE%B%RED%] %WHITE%Back to Main Menu                                             %RED%│%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
set "C_CHOICE="
set /p "C_CHOICE=    %RED%> %WHITE%Select Connection Type: %RESET%"
if defined C_CHOICE set "C_CHOICE=!C_CHOICE: =!"

if "%C_CHOICE%"=="1" (
    set "CONN_TYPE=Fiber"
    call :SAVE_STATE
    goto MAIN_MENU
)
if "%C_CHOICE%"=="2" (
    set "CONN_TYPE=VDSL"
    call :SAVE_STATE
    goto MAIN_MENU
)
if "%C_CHOICE%"=="3" (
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
echo     %RED%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%│  %WHITE%ADVANCED SETTINGS                                      %RED%Page 1 / 3 %RED%│%RESET%
echo     %RED%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%│  %RED%[%WHITE%1%RED%] %WHITE%MTU Size                 : %RED%[%WHITE%!MTU_DISP!%RED%]!MTU_SPACES!%RED%│%RESET%
echo     %RED%│  %RED%[%WHITE%2%RED%] %WHITE%Packets Delay            : %RED%[%WHITE%!PACKET_DELAY!ms%RED%]!PD_SPACES!%RED%│%RESET%
echo     %RED%│  %RED%[%WHITE%3%RED%] %WHITE%Network Priority         : %RED%[%WHITE%DSCP !NET_PRIORITY!%RED%]!NP_SPACES!%RED%│%RESET%
echo     %RED%│  %RED%[%WHITE%4%RED%] %WHITE%Congestion Provider      : %RED%[%WHITE%!CONG_DISP!%RED%]!CONG_SPACES!%RED%│%RESET%
echo     %RED%│  %RED%[%WHITE%5%RED%] %WHITE%Ghast Priority Mode      : %RED%[%WHITE%!GHAST_PRIO_DISP!%RED%]!GPRIO_SPACES!%RED%│%RESET%
echo     %RED%│  %RED%[%WHITE%6%RED%] %WHITE%Power Saving Features    : %RED%[%WHITE%!POW_SAVE_DISP!%RED%]!PSAVE_SPACES!%RED%│%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%│  %RED%[%WHITE%N%RED%] %WHITE%Next Page                                                     %RED%│%RESET%
echo     %RED%│  %RED%[%WHITE%B%RED%] %WHITE%Back to Main Menu                                             %RED%│%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
if defined ADV_TEST exit /b 0
set "ADV_CHOICE="
set /p "ADV_CHOICE=    %RED%> %WHITE%Select Advanced Option: %RESET%"
if defined ADV_CHOICE set "ADV_CHOICE=!ADV_CHOICE: =!"

if "%ADV_CHOICE%"=="1" goto MENU_ADV_MTU
if "%ADV_CHOICE%"=="2" goto MENU_ADV_DELAY
if "%ADV_CHOICE%"=="3" goto MENU_ADV_PRIORITY
if "%ADV_CHOICE%"=="4" goto MENU_CONGESTION
if "%ADV_CHOICE%"=="5" (
    if "!GHAST_PRIORITY!"=="1" (set "GHAST_PRIORITY=0") else (set "GHAST_PRIORITY=1")
    call :SAVE_STATE
    goto MENU_ADV
)
if "%ADV_CHOICE%"=="6" (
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
:: ADVANCED SETTINGS PAGE 2 (UTILITIES & MAINTENANCE)
:: -----------------------------------------------------------------------------
:MENU_ADV_P2
cls
call :PRINT_HEADER
echo     %RED%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%│  %WHITE%ADVANCED SETTINGS                                      %RED%Page 2 / 3 %RED%│%RESET%
echo     %RED%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%│  %RED%[%WHITE%1%RED%] %WHITE%Flush DNS Cache                                               %RED%│%RESET%
echo     %RED%│  %RED%[%WHITE%2%RED%] %WHITE%Create Configuration Backup                                   %RED%│%RESET%
echo     %RED%│  %RED%[%WHITE%3%RED%] %WHITE%Restore Previous Backup                                       %RED%│%RESET%
echo     %RED%│  %RED%[%WHITE%4%RED%] %WHITE%Reset TCP/IP Stack ^& Winsock                                  %RED%│%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%│  %RED%[%WHITE%N%RED%] %WHITE%Next Page                                                     %RED%│%RESET%
echo     %RED%│  %RED%[%WHITE%P%RED%] %WHITE%Previous Page                                                 %RED%│%RESET%
echo     %RED%│  %RED%[%WHITE%B%RED%] %WHITE%Back to Main Menu                                             %RED%│%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
if defined ADV_TEST exit /b 0
set "P2_CHOICE="
set /p "P2_CHOICE=    %RED%> %WHITE%Select Utility Option: %RESET%"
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
echo     %RED%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%│  %WHITE%ADVANCED SETTINGS                                      %RED%Page 3 / 3 %RED%│%RESET%
echo     %RED%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%│  %RED%[%WHITE%1%RED%] %WHITE%Apply on Windows Startup : %RED%[%WHITE%!STARTUP_DISP!%RED%]!STARTUP_SPACES!%RED%│%RESET%
echo     %RED%│  %RED%[%WHITE%2%RED%] %WHITE%System TCP/IP Tweaks     : %RED%[%WHITE%!SYS_TWEAKS_DISP!%RED%]!SYS_TWEAKS_SPACES!%RED%│%RESET%
echo     %RED%│  %RED%[%WHITE%3%RED%] %WHITE%Hardware NIC Tweaks      : %RED%[%WHITE%!NIC_START_DISP!%RED%]!NIC_START_SPACES!%RED%│%RESET%
echo     %RED%│  %RED%[%WHITE%4%RED%] %WHITE%Minecraft QoS Engine     : %RED%[%WHITE%!QOS_START_DISP!%RED%]!QOS_START_SPACES!%RED%│%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%│  %RED%[%WHITE%N%RED%] %WHITE%Next Page (Page 1)                                            %RED%│%RESET%
echo     %RED%│  %RED%[%WHITE%P%RED%] %WHITE%Previous Page                                                 %RED%│%RESET%
echo     %RED%│  %RED%[%WHITE%B%RED%] %WHITE%Back to Main Menu                                             %RED%│%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
if defined ADV_TEST exit /b 0
set "P3_CHOICE="
set /p "P3_CHOICE=    %RED%> %WHITE%Select Setting Option: %RESET%"
if defined P3_CHOICE set "P3_CHOICE=!P3_CHOICE: =!"

if "%P3_CHOICE%"=="1" (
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
    if "!SYSTEM_TWEAKS!"=="1" (
        set "SYSTEM_TWEAKS=0"
    ) else (
        set "SYSTEM_TWEAKS=1"
    )
    call :SAVE_STATE
    goto MENU_ADV_P3
)
if "%P3_CHOICE%"=="3" (
    if "!NIC_TWEAKS_START!"=="1" (
        set "NIC_TWEAKS_START=0"
    ) else (
        set "NIC_TWEAKS_START=1"
    )
    call :SAVE_STATE
    goto MENU_ADV_P3
)
if "%P3_CHOICE%"=="4" (
    if "!QOS_ENGINE_START!"=="1" (
        set "QOS_ENGINE_START=0"
    ) else (
        set "QOS_ENGINE_START=1"
    )
    call :SAVE_STATE
    goto MENU_ADV_P3
)
if /i "%P3_CHOICE%"=="N" goto MENU_ADV
if /i "%P3_CHOICE%"=="P" goto MENU_ADV_P2
if /i "%P3_CHOICE%"=="B" goto MAIN_MENU
if /i "%P3_CHOICE%"=="Q" exit /b 0
if /i "%P3_CHOICE%"=="X" exit /b 0
goto MENU_ADV_P3

:: -----------------------------------------------------------------------------
:: SUB-MENU: MTU SIZE
:: -----------------------------------------------------------------------------
:MENU_ADV_MTU
cls
call :PRINT_HEADER
echo     %RED%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%│  %WHITE%MTU SIZE                                                         %RED%│%RESET%
echo     %RED%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%│  %RED%[%WHITE%1%RED%] %WHITE%Automatic (1500)                                              %RED%│%RESET%
echo     %RED%│  %RED%[%WHITE%2%RED%] %WHITE%Custom (576-1500)                                             %RED%│%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%│  %RED%[%WHITE%B%RED%] %WHITE%Back to Advanced Settings                                     %RED%│%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
set "MTU_CHOICE="
set /p "MTU_CHOICE=    %RED%> %WHITE%Select MTU Option: %RESET%"
if defined MTU_CHOICE set "MTU_CHOICE=!MTU_CHOICE: =!"

if "%MTU_CHOICE%"=="1" (
    set "MTU_AUTO=1"
    set "MTU_VAL=1500"
    call :SAVE_STATE
    goto MENU_ADV
)
if "%MTU_CHOICE%"=="2" (
    set "C_MTU="
    set /p "C_MTU=    %RED%> %WHITE%Enter MTU Value (576-1500): %RESET%"
    if defined C_MTU set "C_MTU=!C_MTU: =!"
    set "IS_NUM=1"
    for /f "delims=0123456789" %%A in ("!C_MTU!") do set "IS_NUM=0"
    if "!IS_NUM!"=="1" (
        if !C_MTU! GEQ 576 if !C_MTU! LEQ 1500 (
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
set "PD_P=                                             "
if !PACKET_DELAY! GEQ 10 set "PD_P=                                            "
if !PACKET_DELAY! GEQ 100 set "PD_P=                                           "
echo     %RED%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%│  %WHITE%PACKETS DELAY                                                    %RED%│%RESET%
echo     %RED%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%│  %WHITE%Current Value : %RED%[%WHITE%!PACKET_DELAY!ms%RED%]%WHITE%!PD_P!%RED%│%RESET%
echo     %RED%│  %WHITE%Allowed Range : 0 - 100 ms                                        %RED%│%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%│  %RED%[%WHITE%B%RED%] %WHITE%Back to Advanced Settings                                     %RED%│%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
set "NEW_PD="
set /p "NEW_PD=    %RED%> %WHITE%Enter Delay in ms (0-100): %RESET%"
if defined NEW_PD set "NEW_PD=!NEW_PD: =!"
if /i "!NEW_PD!"=="B" goto MENU_ADV
if defined NEW_PD (
    set "IS_NUM=1"
    for /f "delims=0123456789" %%A in ("!NEW_PD!") do set "IS_NUM=0"
    if "!IS_NUM!"=="1" (
        if !NEW_PD! GEQ 0 if !NEW_PD! LEQ 100 (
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
set "NP_P=                                          "
if !NET_PRIORITY! GEQ 10 set "NP_P=                                         "
echo     %RED%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%│  %WHITE%NETWORK PRIORITY                                                 %RED%│%RESET%
echo     %RED%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%│  %WHITE%Current Value : %RED%[%WHITE%DSCP !NET_PRIORITY!%RED%]%WHITE%!NP_P!%RED%│%RESET%
echo     %RED%│  %WHITE%Allowed Range : 0 - 63 DSCP                                       %RED%│%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%│  %RED%[%WHITE%B%RED%] %WHITE%Back to Advanced Settings                                     %RED%│%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
if defined ADV_TEST exit /b 0
set "NEW_NP="
set /p "NEW_NP=    %RED%> %WHITE%Enter DSCP Value (0-63): %RESET%"
if defined NEW_NP set "NEW_NP=!NEW_NP: =!"
if /i "!NEW_NP!"=="B" goto MENU_ADV
if defined NEW_NP (
    set "IS_NUM=1"
    for /f "delims=0123456789" %%A in ("!NEW_NP!") do set "IS_NUM=0"
    if "!IS_NUM!"=="1" (
        if !NEW_NP! GEQ 0 if !NEW_NP! LEQ 63 (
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
echo     %RED%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%│  %WHITE%CONGESTION PROVIDER                                              %RED%│%RESET%
echo     %RED%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%│  %RED%[%WHITE%1%RED%] %WHITE%Default                                                        %RED%│%RESET%
echo     %RED%│  %RED%[%WHITE%2%RED%] %WHITE%CUBIC                                                          %RED%│%RESET%
echo     %RED%│  %RED%[%WHITE%3%RED%] %WHITE%NewReno                                                        %RED%│%RESET%
echo     %RED%│  %RED%[%WHITE%4%RED%] %WHITE%CTCP                                                           %RED%│%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%│  %RED%[%WHITE%B%RED%] %WHITE%Back to Advanced Settings                                     %RED%│%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
set "CONG_CHOICE="
set /p "CONG_CHOICE=    %RED%> %WHITE%Select Congestion Provider: %RESET%"
if defined CONG_CHOICE set "CONG_CHOICE=!CONG_CHOICE: =!"

if "%CONG_CHOICE%"=="1" (
    set "CONGESTION=Default"
    call :SAVE_STATE
    goto MENU_ADV
)
if "%CONG_CHOICE%"=="2" (
    set "CONGESTION=CUBIC"
    call :SAVE_STATE
    goto MENU_ADV
)
if "%CONG_CHOICE%"=="3" (
    set "CONGESTION=NewReno"
    call :SAVE_STATE
    goto MENU_ADV
)
if "%CONG_CHOICE%"=="4" (
    set "CONGESTION=CTCP"
    call :SAVE_STATE
    goto MENU_ADV
)
if /i "%CONG_CHOICE%"=="B" goto MENU_ADV
goto MENU_CONGESTION

:: -----------------------------------------------------------------------------
:: SILENT BOOT EXECUTION (Triggered by Run on Windows Startup)
:: -----------------------------------------------------------------------------
:SILENT_START
call :INIT_CONFIG
call :START_OPTIMIZER_CORE
exit /b 0

:: -----------------------------------------------------------------------------
:: CORE OPTIMIZER ENGINE (APPLY ALL CONFIGURATIONS)
:: -----------------------------------------------------------------------------
:START_OPTIMIZER
cls
call :PRINT_HEADER
echo     %RED%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %RED%│  %WHITE%APPLYING LOW-LATENCY NETWORK SERVICES AND OPTIMIZATIONS...        %RED%│%RESET%
echo     %RED%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.

call :START_OPTIMIZER_CORE

set "STATUS=RUNNING"
call :SAVE_STATE

echo.
echo     %GREEN%[!] Network services started successfully.%RESET%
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

:: 2. Base TCP Global Parameters
echo     [*] Configuring Windows TCP/IP global parameters...
netsh int tcp set global autotuninglevel=%TUNING% >nul 2>&1
netsh int tcp set global rss=enabled >nul 2>&1
netsh int tcp set global rsc=disabled >nul 2>&1
netsh int tcp set global ecncapability=disabled >nul 2>&1
netsh int tcp set global timestamps=disabled >nul 2>&1
netsh int tcp set global chimney=disabled >nul 2>&1
netsh int tcp set global nonsackrttresiliency=disabled >nul 2>&1
netsh int tcp set global maxsynretransmissions=2 >nul 2>&1

:: 3. Stability Mode (Fast SYN Retransmit & SACK)
if "%STABLE%"=="1" (
    netsh int tcp set global fastopen=enabled >nul 2>&1
    netsh int tcp set global sack=enabled >nul 2>&1
) else (
    netsh int tcp set global fastopen=disabled >nul 2>&1
    netsh int tcp set global sack=disabled >nul 2>&1
)

:: 4. Competitive Anticheat Mode & TCP Supplemental Template
if "%COMPETITIVE%"=="1" (
    netsh int tcp set supplemental template=compat congestionprovider=%CONGESTION% delayedacktimeout=%PACKET_DELAY% >nul 2>&1
    netsh int tcp set supplemental template=internet congestionprovider=%CONGESTION% delayedacktimeout=%PACKET_DELAY% >nul 2>&1
    netsh int tcp set supplemental template=datacenter congestionprovider=%CONGESTION% delayedacktimeout=%PACKET_DELAY% >nul 2>&1
    reg add "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" /v "DefaultTTL" /t REG_DWORD /d 64 /f >nul 2>&1
    reg add "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" /v "TcpInitialRTT" /t REG_DWORD /d 2000 /f >nul 2>&1
) else (
    netsh int tcp set supplemental template=custom congestionprovider=%CONGESTION% delayedacktimeout=%PACKET_DELAY% >nul 2>&1
    netsh int tcp set supplemental template=internet congestionprovider=%CONGESTION% delayedacktimeout=%PACKET_DELAY% >nul 2>&1
    reg add "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" /v "DefaultTTL" /t REG_DWORD /d 64 /f >nul 2>&1
)

:: 5. Smart Packets: Background Process and Service Engine
if "%SMART_PACKETS%"=="1" (
    echo     [*] Initializing Smart Packets engine...
    sc config BITS start= delayed-auto >nul 2>&1
    net start BITS >nul 2>&1
    for /f "tokens=3" %%A in ('sc queryex "BITS" 2^>nul ^| findstr /i "PID"') do (
        if not "%%A"=="0" if not "%%A"=="" (
            wmic process where ProcessId=%%A CALL setpriority "realtime" >nul 2>&1
        )
    )
    wmic process where name="mqsvc.exe" CALL setpriority "high priority" >nul 2>&1
    wmic process where name="mqtgsvc.exe" CALL setpriority "high priority" >nul 2>&1
    sc config Dnscache start= demand >nul 2>&1
)

:: 6. Latency & Responsiveness Tuning
echo     [*] Tuning system latency and responsiveness thresholds...
reg add "HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile" /v "NetworkThrottlingIndex" /t REG_DWORD /d 4294967295 /f >nul 2>&1
reg add "HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile" /v "SystemResponsiveness" /t REG_DWORD /d %RESPONSIVENESS% /f >nul 2>&1

:: 7. Universal Network Interfaces Configuration
set "NET_KEY=HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces"
for /f "tokens=*" %%K in ('reg query "%NET_KEY%" 2^>nul') do (
    reg query "%%K" /v "IPAddress" >nul 2>&1
    if not errorlevel 1 (
        reg add "%%K" /v "TcpAckFrequency" /t REG_DWORD /d %LATENCY% /f >nul 2>&1
        reg add "%%K" /v "TCPDelAckTicks" /t REG_DWORD /d 0 /f >nul 2>&1
        reg add "%%K" /v "TcpNoDelay" /t REG_DWORD /d 1 /f >nul 2>&1
        if "%MTU_AUTO%"=="0" (
            reg add "%%K" /v "MTU" /t REG_DWORD /d %MTU_VAL% /f >nul 2>&1
        )
    )
    reg query "%%K" /v "DhcpIPAddress" >nul 2>&1
    if not errorlevel 1 (
        reg add "%%K" /v "TcpAckFrequency" /t REG_DWORD /d %LATENCY% /f >nul 2>&1
        reg add "%%K" /v "TCPDelAckTicks" /t REG_DWORD /d 0 /f >nul 2>&1
        reg add "%%K" /v "TcpNoDelay" /t REG_DWORD /d 1 /f >nul 2>&1
        if "%MTU_AUTO%"=="0" (
            reg add "%%K" /v "MTU" /t REG_DWORD /d %MTU_VAL% /f >nul 2>&1
        )
    )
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

:: 9. High Priority Process and Minecraft QoS Engine
if "%QOS_ENGINE_START%"=="1" if "%GHAST_PRIORITY%"=="1" (
    echo     [*] Applying Minecraft high priority process and QoS profiles...
    set "IFEO=HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options"
    reg add "!IFEO!\javaw.exe\PerfOptions" /v "CpuPriorityClass" /t REG_DWORD /d 3 /f >nul 2>&1
    reg add "!IFEO!\javaw.exe\PerfOptions" /v "IoPriority" /t REG_DWORD /d 3 /f >nul 2>&1
    reg add "!IFEO!\java.exe\PerfOptions" /v "CpuPriorityClass" /t REG_DWORD /d 3 /f >nul 2>&1
    reg add "!IFEO!\java.exe\PerfOptions" /v "IoPriority" /t REG_DWORD /d 3 /f >nul 2>&1

    set "MMCSS_GAMES=HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile\Tasks\Games"
    reg add "!MMCSS_GAMES!" /v "Affinity" /t REG_DWORD /d 0 /f >nul 2>&1
    reg add "!MMCSS_GAMES!" /v "Background Only" /t REG_SZ /d "False" /f >nul 2>&1
    reg add "!MMCSS_GAMES!" /v "Clock Rate" /t REG_DWORD /d 10000 /f >nul 2>&1
    reg add "!MMCSS_GAMES!" /v "GPU Priority" /t REG_DWORD /d 8 /f >nul 2>&1
    reg add "!MMCSS_GAMES!" /v "Priority" /t REG_DWORD /d 6 /f >nul 2>&1
    reg add "!MMCSS_GAMES!" /v "Scheduling Category" /t REG_SZ /d "High" /f >nul 2>&1
    reg add "!MMCSS_GAMES!" /v "SFIO Priority" /t REG_SZ /d "High" /f >nul 2>&1

    wmic process where name="javaw.exe" CALL setpriority "realtime" >nul 2>&1
    wmic process where name="java.exe" CALL setpriority "realtime" >nul 2>&1

    reg add "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\QoS" /v "Do not use NLA" /t REG_SZ /d "1" /f >nul 2>&1
    reg add "HKLM\SOFTWARE\Policies\Microsoft\Windows\QoS\OpenGhastGame" /v "Version" /t REG_SZ /d "1.0" /f >nul 2>&1
    reg add "HKLM\SOFTWARE\Policies\Microsoft\Windows\QoS\OpenGhastGame" /v "Application Name" /t REG_SZ /d "javaw.exe" /f >nul 2>&1
    reg add "HKLM\SOFTWARE\Policies\Microsoft\Windows\QoS\OpenGhastGame" /v "Protocol" /t REG_SZ /d "TCP" /f >nul 2>&1
    reg add "HKLM\SOFTWARE\Policies\Microsoft\Windows\QoS\OpenGhastGame" /v "Local Port" /t REG_SZ /d "*" /f >nul 2>&1
    reg add "HKLM\SOFTWARE\Policies\Microsoft\Windows\QoS\OpenGhastGame" /v "Remote Port" /t REG_SZ /d "25565" /f >nul 2>&1
    reg add "HKLM\SOFTWARE\Policies\Microsoft\Windows\QoS\OpenGhastGame" /v "DSCP Value" /t REG_SZ /d "%NET_PRIORITY%" /f >nul 2>&1
)

:: 10. System TCP/IP Tweaks
if "%SYSTEM_TWEAKS%"=="1" (
    echo     [*] Applying core TCP/IP stack optimizations...
    reg add "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" /v "DeadGWDetectDefault" /t REG_DWORD /d 0 /f >nul 2>&1
    reg add "HKLM\SOFTWARE\Policies\Microsoft\Windows\Psched" /v "NonBestEffortLimit" /t REG_DWORD /d 0 /f >nul 2>&1
    reg add "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" /v "DisableTaskOffload" /t REG_DWORD /d 0 /f >nul 2>&1
    reg add "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" /v "EnablePMTUBHDetect" /t REG_DWORD /d 1 /f >nul 2>&1
    reg add "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" /v "EnablePMTUDiscovery" /t REG_DWORD /d 0 /f >nul 2>&1
    reg add "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" /v "DontAddDefaultGatewayDefault" /t REG_DWORD /d 0 /f >nul 2>&1
    reg add "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" /v "SyncDomainWithMembership" /t REG_DWORD /d 1 /f >nul 2>&1
    reg add "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" /v "Tcp1323Opts" /t REG_DWORD /d 0 /f >nul 2>&1
    reg add "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" /v "ForwardBroadcasts" /t REG_DWORD /d 0 /f >nul 2>&1
    reg add "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" /v "IPEnableRouter" /t REG_DWORD /d 1 /f >nul 2>&1
    reg add "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\QoS" /v "Do not use NLA" /t REG_SZ /d "1" /f >nul 2>&1
    reg delete "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" /v "EnableICMPRedirect" /f >nul 2>&1
)

:: 11. Hardware Physical NIC Optimization (MSI Mode & Device Priority)
if "%NIC_TWEAKS_START%"=="1" (
    echo     [*] Optimizing physical network adapters and MSI affinity...
    for /f "tokens=*" %%D in ('reg query "HKLM\SYSTEM\CurrentControlSet\Control\Class\{4d36e972-e325-11ce-bfc1-08002be10318}" 2^>nul') do (
        reg query "%%D" /v "ProviderName" >nul 2>&1
        if not errorlevel 1 (
            reg add "%%D" /v "*ReceiveBuffers" /t REG_SZ /d "2048" /f >nul 2>&1
            reg add "%%D" /v "*TransmitBuffers" /t REG_SZ /d "2048" /f >nul 2>&1
            reg add "%%D" /v "*FlowControl" /t REG_SZ /d "0" /f >nul 2>&1
            reg add "%%D" /v "*InterruptModeration" /t REG_SZ /d "0" /f >nul 2>&1
            reg add "%%D" /v "*PriorityVLANTag" /t REG_SZ /d "0" /f >nul 2>&1
            reg add "%%D" /v "AutoPowerSaveModeEnabled" /t REG_SZ /d "0" /f >nul 2>&1
            reg add "%%D" /v "EnergyEfficientEthernet" /t REG_SZ /d "0" /f >nul 2>&1
            reg add "%%D" /v "ReduceSpeedOnPowerDown" /t REG_SZ /d "0" /f >nul 2>&1
        )
    )
    for /f "skip=1 tokens=*" %%A in ('wmic path Win32_NetworkAdapter where "AdapterTypeID=0 or AdapterTypeID=9" get PNPDeviceID 2^>nul') do (
        if not "%%A"=="" (
            set "PNP_ID=%%A"
            if "!PNP_ID:~0,4!"=="PCI\" (
                set "PNP_ID=!PNP_ID:~4!"
                for /f "delims=\" %%B in ("!PNP_ID!") do set "DEV_PFX=%%B"
                for /f "delims=" %%C in ('reg query "HKLM\SYSTEM\CurrentControlSet\Enum\PCI\!DEV_PFX!" 2^>nul') do (
                    reg add "%%C\Device Parameters\Interrupt Management\MessageSignaledInterruptProperties" /v "MSISupported" /t REG_DWORD /d 1 /f >nul 2>&1
                    reg add "%%C\Device Parameters\Interrupt Management\Affinity Policy" /v "DevicePriority" /t REG_DWORD /d 3 /f >nul 2>&1
                )
            )
        )
    )
)
exit /b 0

:: -----------------------------------------------------------------------------
:: RESTORE WINDOWS STOCK DEFAULTS
:: -----------------------------------------------------------------------------
:STOP_OPTIMIZER
cls
call :PRINT_HEADER
echo     %RED%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %RED%│  %WHITE%STOPPING NETWORK SERVICES AND RESTORING DEFAULTS...               %RED%│%RESET%
echo     %RED%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.

echo     [*] Restoring Windows TCP default parameters...
netsh int tcp set global autotuninglevel=normal >nul 2>&1
netsh int tcp set global rss=default >nul 2>&1
netsh int tcp set global rsc=default >nul 2>&1
netsh int tcp set global ecncapability=default >nul 2>&1
netsh int tcp set global timestamps=default >nul 2>&1
netsh int tcp set global chimney=default >nul 2>&1
netsh int tcp set global nonsackrttresiliency=default >nul 2>&1
netsh int tcp set global maxsynretransmissions=2 >nul 2>&1
netsh int tcp set global fastopen=default >nul 2>&1
netsh int tcp set global sack=default >nul 2>&1
netsh int tcp set supplemental template=internet congestionprovider=default delayedacktimeout=40 >nul 2>&1

echo     [*] Restoring multimedia scheduling and network throttling...
reg delete "HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile" /v "NetworkThrottlingIndex" /f >nul 2>&1
reg delete "HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile" /v "SystemResponsiveness" /f >nul 2>&1

echo     [*] Cleaning TCP interface overrides...
set "NET_KEY=HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces"
for /f "tokens=*" %%K in ('reg query "%NET_KEY%" 2^>nul') do (
    reg delete "%%K" /v "TcpAckFrequency" /f >nul 2>&1
    reg delete "%%K" /v "TCPDelAckTicks" /f >nul 2>&1
    reg delete "%%K" /v "TcpNoDelay" /f >nul 2>&1
    reg delete "%%K" /v "MTU" /f >nul 2>&1
)

echo     [*] Cleaning QoS policies and process priority entries...
reg delete "HKLM\SOFTWARE\Policies\Microsoft\Windows\QoS\OpenGhastGame" /f >nul 2>&1
reg delete "HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\javaw.exe\PerfOptions" /f >nul 2>&1
reg delete "HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\java.exe\PerfOptions" /f >nul 2>&1

echo     [*] Restoring core TCP/IP stack default keys...
reg delete "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" /v "DeadGWDetectDefault" /f >nul 2>&1
reg delete "HKLM\SOFTWARE\Policies\Microsoft\Windows\Psched" /v "NonBestEffortLimit" /f >nul 2>&1
reg delete "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" /v "DisableTaskOffload" /f >nul 2>&1
reg delete "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" /v "EnablePMTUBHDetect" /f >nul 2>&1
reg delete "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" /v "EnablePMTUDiscovery" /f >nul 2>&1
reg delete "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" /v "DontAddDefaultGatewayDefault" /f >nul 2>&1
reg delete "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" /v "SyncDomainWithMembership" /f >nul 2>&1
reg delete "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" /v "Tcp1323Opts" /f >nul 2>&1
reg delete "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" /v "ForwardBroadcasts" /f >nul 2>&1
reg delete "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" /v "IPEnableRouter" /f >nul 2>&1
reg delete "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\QoS" /v "Do not use NLA" /f >nul 2>&1

set "STATUS=STOPPED"
call :SAVE_STATE

echo.
echo     %GREEN%[!] Network services stopped. Defaults restored.%RESET%
echo.
echo     %GRAY%Press any key to return to the control panel...%RESET%
pause >nul
goto MAIN_MENU

:: -----------------------------------------------------------------------------
:: ADVANCED UTILITY: FLUSH DNS RESOLVER CACHE
:: -----------------------------------------------------------------------------
:ADV_FLUSH_DNS
cls
call :PRINT_HEADER
echo     %RED%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %RED%│  %WHITE%FLUSHING DNS RESOLVER CACHE...                               %RED%│%RESET%
echo     %RED%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
ipconfig /flushdns >nul 2>&1
nbtstat -R >nul 2>&1
nbtstat -RR >nul 2>&1
echo     %GREEN%[!] DNS resolver cache successfully flushed.%RESET%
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
echo     %RED%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %RED%│  %WHITE%CREATING CONFIGURATION BACKUP SNAPSHOT...                    %RED%│%RESET%
echo     %RED%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
set "BK_TIME=%DATE:~-4%%DATE:~4,2%%DATE:~7,2%_%TIME:~0,2%%TIME:~3,2%%TIME:~6,2%"
set "BK_TIME=%BK_TIME: =0%"
set "SNAP_FILE=%BACKUP_DIR%\snapshot_%BK_TIME%.reg"
reg export "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" "%SNAP_FILE%" /y >nul 2>&1
copy /y "%CONFIG_FILE%" "%BACKUP_DIR%\config_%BK_TIME%.ini" >nul 2>&1
echo     %GREEN%[!] Backup successfully created at:%RESET%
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
echo     %RED%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %RED%│  %WHITE%RESTORING CONFIGURATION FROM BACKUP...                    %RED%│%RESET%
echo     %RED%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
if exist "%BACKUP_DIR%\pre_optimize_backup.reg" (
    echo     [*] Restoring pre-optimization snapshot...
    reg import "%BACKUP_DIR%\pre_optimize_backup.reg" >nul 2>&1
    echo     %GREEN%[!] Registry state successfully restored.%RESET%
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
echo     %RED%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %RED%│  %WHITE%RESETTING TCP/IP STACK AND WINSOCK CATALOG...             %RED%│%RESET%
echo     %RED%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
echo     [*] Resetting Winsock catalog...
netsh winsock reset >nul 2>&1
echo     [*] Resetting IPv4 stack...
netsh int ip reset >nul 2>&1
echo     [*] Resetting TCP parameters...
netsh int tcp reset >nul 2>&1
echo.
echo     %GREEN%[!] Network stack reset complete. A reboot is recommended.%RESET%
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
) > "%CONFIG_FILE%"
exit /b

:: -----------------------------------------------------------------------------
:: SUBROUTINE: PRINT HEADER (Centered ASCII Logo: OPEN in Red, GHAST in White)
:: -----------------------------------------------------------------------------
:PRINT_HEADER
echo.
echo      %RED%   ____  _____  ______ _   _ %WHITE%   _____ _    _           _____ _______ %RESET%
echo      %RED%  / __ \^|  __ \^|  ____^| \ ^| ^|%WHITE%  / ____^| ^|  ^| ^|   /\    / ____^|__   __^|%RESET%
echo      %RED% ^| ^|  ^| ^| ^|__) ^| ^|__  ^|  \^| ^|%WHITE% ^| ^|  __^| ^|__^| ^|  /  \  ^| (___    ^| ^|   %RESET%
echo      %RED% ^| ^|  ^| ^|  ___/^|  __^| ^| . ` ^|%WHITE% ^| ^| ^|_ ^|  __  ^| / /\ \  \___ \   ^| ^|   %RESET%
echo      %RED% ^| ^|__^| ^| ^|    ^| ^|____^| ^|\  ^|%WHITE% ^| ^|__^| ^| ^|  ^| ^|/ ____ \ ____) ^|  ^| ^|   %RESET%
echo      %RED%  \____/^|_^|    ^|______^|_^| \_^|%WHITE%  \_____^|_^|  ^|_/_/    \_\_____/   ^|_^|   %RESET%
echo.
exit /b

:: -----------------------------------------------------------------------------
:: SUBROUTINE: PRINT GHAST FACE (Dead Center Horizontally ^& Vertically, All White)
:: -----------------------------------------------------------------------------
:PRINT_GHAST_FACE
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
echo     %RED%┌────────────────────────────────────────────────────────────────────┐%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%│  %WHITE%SAFETY DISCLAIMER ^& SYSTEM AGREEMENT                              %RED%│%RESET%
echo     %RED%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%│  %YELLOW%1.%WHITE% Everything is %WHITE%"use at your own risk"%WHITE%.                          %RED%│%RESET%
echo     %RED%│     %WHITE%We are %RED%NOT LIABLE%WHITE% if you damage your system in any way         %RED%│%RESET%
echo     %RED%│     %GRAY%(ex. not following the disclaimers carefully).                 %RED%│%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%│  %YELLOW%2.%WHITE% An automatic restore backup is generated before any changes:   %RED%│%RESET%
echo     %RED%│     %GRAY%Location: !PCT!APPDATA!PCT!\OpenGhast\Backups                          %RED%│%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%│  %WHITE%Press 'Y' to accept and continue, or 'N' to exit.                 %RED%│%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%├────────────────────────────────────────────────────────────────────┤%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%│  %RED%[%WHITE%Y%RED%] %WHITE%Accept and Continue                 %RED%[%WHITE%N%RED%] %WHITE%Exit Program          %RED%│%RESET%
echo     %RED%│                                                                    │%RESET%
echo     %RED%└────────────────────────────────────────────────────────────────────┘%RESET%
echo.
set "DISC_CHOICE="
set /p "DISC_CHOICE=    %RED%> %WHITE%Select [Y/N]: %RESET%"
if defined DISC_CHOICE set "DISC_CHOICE=!DISC_CHOICE: =!"
if /i "!DISC_CHOICE!"=="Y" (
    echo agreed > "%DISCLAIMER_FILE%"
    goto CHECK_UPDATE
)
exit /b 0
