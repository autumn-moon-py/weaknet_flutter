#!/usr/bin/env bash
#
# 一键打包 Android APK。
#
# 默认打 release 正式包，产物统一收集到 dist/ 并带上版本号与 ABI 命名。
#
# 示例:
#   ./scripts/build_apk.sh                     # release 通用包
#   ./scripts/build_apk.sh --split-per-abi     # 按 ABI 拆分（体积更小）
#   ./scripts/build_apk.sh --debug             # 调试包
#   ./scripts/build_apk.sh --version 1.1.0 --build-number 2
#   ./scripts/build_apk.sh --out ~/Desktop/apk
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$PROJECT_ROOT"

MODE="release"
OUT_DIR="$PROJECT_ROOT/dist"
SPLIT_ABI=0
DO_CLEAN=0
BUILD_NAME=""
BUILD_NUMBER=""
FLAVOR=""
OPEN_DIR=0

usage() {
  cat <<'EOF'
用法: ./scripts/build_apk.sh [选项]

构建模式:
      --release         正式包（默认）
      --debug           调试包
      --profile         性能分析包

产物:
      --split-per-abi   按 ABI 分别打包（arm64-v8a / armeabi-v7a / x86_64）
      --out <目录>      产物输出目录（默认 ./dist）

版本:
      --version <x.y.z>     覆盖 versionName（默认取 pubspec.yaml）
      --build-number <n>    覆盖 versionCode（默认取 pubspec.yaml）

其它:
      --flavor <名称>   指定 flavor（需项目已配置 productFlavors）
      --clean           构建前先执行 flutter clean
      --open            构建完成后打开产物目录（macOS）
  -h, --help            显示本帮助
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --release)        MODE="release"; shift ;;
    --debug)          MODE="debug"; shift ;;
    --profile)        MODE="profile"; shift ;;
    --split-per-abi)  SPLIT_ABI=1; shift ;;
    --out)            OUT_DIR="$2"; shift 2 ;;
    --version)        BUILD_NAME="$2"; shift 2 ;;
    --build-number)   BUILD_NUMBER="$2"; shift 2 ;;
    --flavor)         FLAVOR="$2"; shift 2 ;;
    --clean)          DO_CLEAN=1; shift ;;
    --open)           OPEN_DIR=1; shift ;;
    -h|--help)        usage; exit 0 ;;
    *) echo "未知参数: $1" >&2; usage >&2; exit 2 ;;
  esac
done

# ---- 解析 Flutter 命令（项目用 fvm 固定版本）----
if command -v fvm >/dev/null 2>&1; then
  FLUTTER=(fvm flutter)
else
  echo "提示: 未找到 fvm，改用系统 flutter。" >&2
  FLUTTER=(flutter)
fi

if ! "${FLUTTER[@]}" --version >/dev/null 2>&1; then
  echo "错误: flutter 不可用，请先安装 Flutter（推荐 fvm）。" >&2
  exit 1
fi

# ---- 读取版本号 ----
PUBSPEC_VER="$(grep -E '^version:' pubspec.yaml | head -1 | sed -E 's/^version:[[:space:]]*//')"
VERSION_NAME="${PUBSPEC_VER%%+*}"
VERSION_CODE="${PUBSPEC_VER##*+}"
[ "$VERSION_CODE" = "$PUBSPEC_VER" ] && VERSION_CODE="1"
[ -n "$BUILD_NAME" ] && VERSION_NAME="$BUILD_NAME"
[ -n "$BUILD_NUMBER" ] && VERSION_CODE="$BUILD_NUMBER"

echo "=============================================="
echo " 打包 Android APK"
echo "   构建模式 : $MODE"
echo "   版本号   : $VERSION_NAME+$VERSION_CODE"
echo "   拆分 ABI : $([ "$SPLIT_ABI" = 1 ] && echo 是 || echo 否)"
[ -n "$FLAVOR" ] && echo "   Flavor   : $FLAVOR"
echo "   输出目录 : $OUT_DIR"
echo "=============================================="

# ---- 发布签名检查 ----
if [ "$MODE" = "release" ]; then
  if [ -f "android/key.properties" ]; then
    # Gradle 以 android/app 为基准解析 storeFile，这里按同样规则先校验一次，
    # 免得等到 Gradle 跑到 validateSigningRelease 才报一句难懂的错。
    STORE_REL="$(grep -E '^storeFile=' android/key.properties | head -1 | cut -d= -f2- | tr -d '\r' | tr -d ' ')"
    case "$STORE_REL" in
      /*) STORE_PATH="$STORE_REL" ;;
      *)  STORE_PATH="android/app/$STORE_REL" ;;
    esac
    if [ -f "$STORE_PATH" ]; then
      echo "签名: 使用 android/key.properties 中的正式签名（${STORE_REL}）"
    else
      echo "错误: key.properties 指向的 keystore 不存在。" >&2
      echo "      storeFile   = $STORE_REL" >&2
      echo "      Gradle 解析为 = $STORE_PATH" >&2
      echo "      注意 storeFile 是相对 android/app 的路径；若 keystore 在 android/ 下，" >&2
      echo "      应写成 storeFile=../<文件名>.jks" >&2
      exit 1
    fi
  else
    echo "警告: 未找到 android/key.properties，将回退到 debug 签名。" >&2
    echo "      这样打出的包不能用于分发或上架。" >&2
    echo "      生成正式签名: ./scripts/gen_keystore.sh" >&2
    echo >&2
  fi
fi

# ---- 清理 ----
if [ "$DO_CLEAN" = 1 ]; then
  echo "执行 flutter clean ..."
  "${FLUTTER[@]}" clean
fi

# ---- 构建 ----
BUILD_ARGS=(build apk "--$MODE")
[ "$SPLIT_ABI" = 1 ] && BUILD_ARGS+=(--split-per-abi)
[ -n "$FLAVOR" ] && BUILD_ARGS+=(--flavor "$FLAVOR")
[ -n "$BUILD_NAME" ] && BUILD_ARGS+=(--build-name "$BUILD_NAME")
[ -n "$BUILD_NUMBER" ] && BUILD_ARGS+=(--build-number "$BUILD_NUMBER")

echo
echo "执行: ${FLUTTER[*]} ${BUILD_ARGS[*]}"
echo
"${FLUTTER[@]}" "${BUILD_ARGS[@]}"

# ---- 收集产物 ----
SRC_DIR="build/app/outputs/flutter-apk"
if [ ! -d "$SRC_DIR" ]; then
  echo "错误: 未找到产物目录 $SRC_DIR" >&2
  exit 1
fi

mkdir -p "$OUT_DIR"

SUFFIX=""
[ -n "$FLAVOR" ] && SUFFIX="-$FLAVOR"

COPIED=0
# 只收集「本次构建模式 + 本次拆分方式」对应的产物：
# 构建目录里可能残留上次构建的其它模式/形态的包，不能一并收进来。
for f in "$SRC_DIR"/app-*.apk; do
  [ -f "$f" ] || continue
  base="$(basename "$f")"

  # 文件名必须以 -<模式>.apk 结尾（排除残留的其它模式包）
  case "$base" in
    *-"$MODE".apk) : ;;
    *) continue ;;
  esac

  # app-release.apk / app-arm64-v8a-release.apk / app-arm64-v8a-myflavor-release.apk
  if [ "$base" = "app${SUFFIX}-${MODE}.apk" ]; then
    abi="universal"
  else
    abi="${base#app-}"
    abi="${abi%-${MODE}.apk}"
    abi="${abi#"$FLAVOR"-}"
  fi

  # 拆分模式只收 ABI 包，非拆分模式只收通用包
  if [ "$SPLIT_ABI" = 1 ]; then
    if [ "$abi" = "universal" ]; then continue; fi
  else
    if [ "$abi" != "universal" ]; then continue; fi
  fi

  dest="$OUT_DIR/weaknet-${VERSION_NAME}+${VERSION_CODE}${SUFFIX}-${abi}.apk"
  cp -f "$f" "$dest"

  size="$(du -h "$dest" | cut -f1 | tr -d ' ')"
  sum="$(shasum -a 256 "$dest" | cut -d' ' -f1)"
  echo
  echo "产物: $dest"
  echo "  大小: $size"
  echo "  SHA256: $sum"
  COPIED=$((COPIED + 1))
done

if [ "$COPIED" = 0 ]; then
  echo "错误: 没有找到任何 APK 产物，请检查上面的构建日志。" >&2
  exit 1
fi

echo
echo "完成，共 $COPIED 个 APK，位于: $OUT_DIR"

if [ "$OPEN_DIR" = 1 ]; then
  case "$(uname -s)" in
    Darwin) open "$OUT_DIR" ;;
  esac
fi
