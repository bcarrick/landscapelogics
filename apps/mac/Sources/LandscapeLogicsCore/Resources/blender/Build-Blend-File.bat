@echo off
rem Builds the .blend file from this Landscape Logics export. Double-click to run.
cd /d "%~dp0"
set "BLENDER="
for /d %%D in ("%ProgramFiles%\Blender Foundation\Blender*") do if exist "%%D\blender.exe" set "BLENDER=%%D\blender.exe"
if not defined BLENDER for /f "delims=" %%B in ('where blender 2^>nul') do if not defined BLENDER set "BLENDER=%%B"
if not defined BLENDER (
  echo Blender wasn't found. Install it from https://www.blender.org/download/
  echo or open Blender, go to the Scripting tab, open build_blend.py and click Run Script.
  pause
  exit /b 1
)
echo Using %BLENDER%
"%BLENDER%" --background --python-exit-code 1 --python "%~dp0build_blend.py"
if errorlevel 1 (
  echo Something went wrong, see above.
  pause
  exit /b 1
)
echo Done.
explorer "%~dp0"
pause
