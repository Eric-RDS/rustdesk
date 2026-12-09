@echo off
REM 一键安装：信任内部签名证书 + 静默安装 RustDesk（自建服务器预设版）
REM 安装后首次启动：设置 → 网络 → Key → 粘贴管理员提供的密钥。

net session >nul 2>&1
if errorlevel 1 (
  echo 请右键选择"以管理员身份运行"。
  pause
  exit /b 1
)

setlocal
set "HERE=%~dp0"

if not exist "%HERE%komeiji-sign.crt" goto :missing
if not exist "%HERE%rustdesk-1.5.5-x86_64.msi" goto :missing

certutil -f -addstore "Root" "%HERE%komeiji-sign.crt" >nul
if errorlevel 1 goto :fail
certutil -f -addstore "TrustedPublisher" "%HERE%komeiji-sign.crt" >nul
if errorlevel 1 goto :fail
echo [1/2] 证书信任已安装。

msiexec /i "%HERE%rustdesk-1.5.5-x86_64.msi" /passive
if errorlevel 1 goto :fail
echo [2/2] 安装完成。
echo.
echo 重要：首次启动后请到 设置 → 网络 → Key，粘贴管理员提供的密钥并保存。
pause
exit /b 0

:missing
echo 缺少 komeiji-sign.crt 或 rustdesk-1.5.5-x86_64.msi，请与本文件放在同一目录。
pause
exit /b 1

:fail
echo 安装过程中出错，请截图联系管理员。
pause
exit /b 1
