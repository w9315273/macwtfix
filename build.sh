#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
fail() { echo "$1" >&2; exit 1; }
[[ -f .signing-id && ! -L .signing-id ]] || fail "请先按 README 中的步骤填写本机签名指纹."
identity="$(cat .signing-id)"
[[ "$identity" =~ ^[[:xdigit:]]{40}$ ]] || fail "本机签名指纹无效, 已停止构建."
keychain="$HOME/Library/Keychains/login.keychain-db"
identifier=local.macwtfix.settings
app=MacWTFix.app
[[ ! -L "$app" ]] || fail "不替换符号链接."
[[ "$(plutil -extract CFBundleIdentifier raw Resources/Info.plist)" == "$identifier" ]] || fail "应用标识不匹配."
expected="identifier \"$identifier\" and certificate leaf = H\"$identity\""
requirement() {
    codesign --display -r- "$1" 2>&1 | sed -n 's/^designated => //p'
}
prior=""
if [[ -e "$app" ]]; then
    codesign --verify --strict -R="identifier \"$identifier\"" "$app"
    # 仅允许同一证书更新, 避免旧版授权意外失效.
    codesign --verify --strict -R="$expected" "$app" || fail "现有版本由其他证书签名, 已停止替换."
    prior="$(requirement "$app")"
    [[ -n "$prior" ]] || fail "无法读取现有版本的签名要求."
fi
mkdir -p .build/ModuleCache .build/MacWTFix.iconset
work="$(mktemp -d .build/build.XXXXXXXX)"
candidate="$work/MacWTFix.app"
flags=(-swift-version 5 -target "$(uname -m)-apple-macos14.0" -module-cache-path "$PWD/.build/ModuleCache")
swiftc "${flags[@]}" Tools/Icon.swift -o .build/icon
.build/icon .build/MacWTFix.iconset
mkdir -p "$candidate/Contents/"{MacOS,Resources}
swiftc -O -whole-module-optimization "${flags[@]}" Sources/*.swift -o "$candidate/Contents/MacOS/MacWTFix"
cp Resources/Info.plist "$candidate/Contents/"
cp .build/MacWTFix.icns "$candidate/Contents/Resources/"
plutil -lint "$candidate/Contents/Info.plist"
codesign --force --sign "$identity" --keychain "$keychain" --timestamp=none "$candidate"
codesign --verify --strict --verbose=2 -R="$expected" "$candidate"
if [[ -n "$prior" ]]; then
    next="$(requirement "$candidate")"
    [[ -n "$next" ]] || fail "无法读取新版本的签名要求."
    codesign --verify --strict -R="$prior" "$candidate"
    codesign --verify --strict -R="$next" "$app"
    echo "新旧版本签名要求双向验证通过."
fi
# 只交换签名后的完整内容, 保留登录项引用的外层目录.
if [[ -d "$app" ]]; then
    [[ -d "$app/Contents" && ! -L "$app/Contents" ]] || fail "应用目录异常, 已停止替换."
    mv "$candidate" "$work/previous"
    swift -module-cache-path .build/ModuleCache Tools/SwapContents.swift "$work/previous/Contents"
    touch "$app"
else
    mv "$candidate" "$app"
fi
codesign --verify --strict -R="$expected" "$app"
echo "$PWD/$app"
