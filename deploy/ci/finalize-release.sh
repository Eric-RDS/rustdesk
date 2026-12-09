#!/usr/bin/env bash
# Release 收尾（无密钥版）：补缺 → 签名 → dist.zip → 清单核对 → 正式发布
# 说明：发布说明不包含服务器地址与密钥；密钥由管理员线下分发给使用者。
set -uo pipefail

TAG="${TAG:?TAG required}"
REPO="${GITHUB_REPOSITORY:?}"
[ -n "${SIGN_CERT_B64:-}" ] && [ -n "${SIGN_KEY_B64:-}" ] || {
  echo "::error::缺少 secrets SIGN_CERT_B64 / SIGN_KEY_B64"
  exit 1
}

mkdir -p .sign signed dist-stage
printf '%s' "$SIGN_CERT_B64" | base64 -d > .sign/cert.crt
printf '%s' "$SIGN_KEY_B64" | base64 -d > .sign/key.pem
chmod 600 .sign/key.pem

echo "== 1/5 下载 Release 现有资产"
rm -rf release-assets && mkdir -p release-assets
gh release download "$TAG" -R "$REPO" -D release-assets || echo "(Release 暂无资产)"

echo "== 2/5 从 workflow artifacts 补齐缺失资产"
shopt -s nullglob globstar
for f in artifacts/**/*.exe artifacts/**/*.msi artifacts/**/*.apk; do
  base="$(basename "$f")"
  case "$base" in
    rustdesk-*template*|rustdesk-*unsigned*) continue ;;
    rustdesk-*) ;;
    *) continue ;;
  esac
  if [ ! -f "release-assets/$base" ]; then
    echo "   补传: $base"
    cp "$f" "release-assets/$base"
    gh release upload "$TAG" "release-assets/$base" -R "$REPO" --clobber
  fi
done

echo "== 3/5 签名全部 exe/msi"
TS_LIST=("http://timestamp.digicert.com" "http://timestamp.acs.microsoft.com" "http://timestamp.sectigo.com")
sign_fail=0
for f in release-assets/*.exe release-assets/*.msi; do
  [ -e "$f" ] || continue
  base="$(basename "$f")"
  case "$base" in rustdesk-*) ;; *) continue ;; esac
  ok=0
  for ts in "${TS_LIST[@]}"; do
    for _try in 1 2 3; do
      rm -f "signed/$base"
      if osslsigncode sign -certs .sign/cert.crt -key .sign/key.pem \
          -n "RustDesk Self-Host Client" -i "https://www.ipv6.komeiji.top" \
          -ts "$ts" -in "$f" -out "signed/$base" >/dev/null 2>&1; then
        echo "   已签名: $base (TSA: $ts)"
        ok=1; break 2
      fi
    done
  done
  if [ "$ok" -ne 1 ]; then
    echo "::error::签名失败: $base"
    sign_fail=1
    continue
  fi
  gh release upload "$TAG" "signed/$base" -R "$REPO" --clobber
done
[ "$sign_fail" -eq 0 ] || exit 1

echo "== 4/5 打包 dist.zip"
MSI="$(ls signed/rustdesk-*-x86_64.msi 2>/dev/null | head -1 || true)"
if [ -n "$MSI" ]; then
  cp deploy/install.bat .sign/cert.crt "$MSI" dist-stage/
  mv dist-stage/cert.crt dist-stage/komeiji-sign.crt
  (cd dist-stage && zip -q "../rustdesk-$TAG-dist.zip" install.bat komeiji-sign.crt "$(basename "$MSI")")
  gh release upload "$TAG" "rustdesk-$TAG-dist.zip" -R "$REPO" --clobber
else
  echo "::error::未找到签名版 x64 MSI，dist.zip 未生成"
  exit 1
fi

echo "== 5/5 资产清单核对 + 正式发布"
mapfile -t ACTUAL < <(gh api "repos/$REPO/releases/tags/$TAG" --jq '.assets[].name')
EXPECTED=(
  rustdesk-1.5.5-x86_64.exe rustdesk-1.5.5-x86_64.msi
  rustdesk-1.5.5-aarch64.exe rustdesk-1.5.5-aarch64.msi
  rustdesk-1.5.5-armv7.apk rustdesk-1.5.5-aarch64.apk rustdesk-1.5.5-x86_64.apk rustdesk-1.5.5-universal.apk
)
missing=0
{
  echo "## Release $TAG 资产清单"
  echo "| 资产 | 状态 |"
  echo "|---|---|"
} >> "$GITHUB_STEP_SUMMARY"
for e in "${EXPECTED[@]}"; do
  if printf '%s\n' "${ACTUAL[@]}" | grep -qx "$e"; then
    echo "| $e | ✅ |" >> "$GITHUB_STEP_SUMMARY"
  else
    echo "| $e | ❌ 缺失 |" >> "$GITHUB_STEP_SUMMARY"
    echo "::warning::缺失资产 $e"
    missing=$((missing + 1))
  fi
done

if [ "$missing" -ne 0 ]; then
  echo "::error::有 $missing 个预期资产缺失，保持 prerelease 状态"
  exit 1
fi

REL_ID=$(gh api "repos/$REPO/releases/tags/$TAG" --jq .id)
gh api -X PATCH "repos/$REPO/releases/$REL_ID" -F prerelease=false -F make_latest=true -f body="$(cat <<'EOF'
RustDesk 1.5.5 自建服务器定制版（内部使用，请勿外传）

## 本版特点
- 已预设服务器地址（信令/中继），安装后仅需填入管理员分发的 Key 一次
- 缺省才填：网络设置可自行修改，用户修改不会被覆盖
- 全部 Windows 产物经内部证书签名（UAC 显示 Komeiji Internal）

## 签名证书 SHA256 指纹
C9:FB:6C:93:E1:54:91:2B:67:29:9E:AF:8E:B4:42:57:D4:BD:F4:CC:C0:DB:A3:0F:2E:DC:4D:36:A4:32:60:A2

## Windows 安装
解压 rustdesk-*-dist.zip → 右键"以管理员身份运行" install.bat

## 配置 Key（必做）
启动 RustDesk → 设置 → 网络 → Key → 粘贴管理员提供的密钥 → 保存
（填入前状态显示未就绪属正常；服务器已启用 Key 强校验，未持钥无法使用服务）

## 安卓
按架构安装 APK（armv8 选 aarch64；不确定装 universal 版）
EOF
)"

echo "完成：Release $TAG 已正式发布"
