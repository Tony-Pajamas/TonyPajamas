@echo off

REM Run the upload server from this script's folder, passing all args
REM (port, -m SIZE, -d DIR, ...) straight through.
python "%~dp0SimpleHTTPServerWithUpload.py" %*
