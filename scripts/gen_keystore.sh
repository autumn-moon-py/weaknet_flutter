#!/usr/bin/env bash
#
# 生成 Android 发布签名（keystore）并写出 android/key.properties。
#
# 只需执行一次。生成后请务必离线备份 .jks 文件与两个密码：
# 丢失后无法再对同一个应用发布更新（只能换包名重新上架）。
#
# 该脚本不会覆盖已有签名；要重新生成请先手动删除这两个文件。
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$PROJECT_ROOT"

KEY_PROPS="android/key.properties"
ALIAS="${KEY_ALIAS:-weaknet}"
STORE_FILE="${KEY_STORE_FILE:-android/weaknet-release.jks}"
DNAME="${KEY_DNAME:-CN=WeakNet, OU=QA, O=awu, L=Shenzhen, ST=Guangdong, C=CN}"
VALIDITY="${KEY_VALIDITY:-10000}"

usage() {
  cat <<'EOF'
用法: ./scripts/gen_keystore.sh [选项]

选项:
  -a, --alias <别名>    密钥别名（默认 weaknet；也可用环境变量 KEY_ALIAS）
  -f, --file <路径>     keystore 输出路径（默认 android/weaknet-release.jks）
  -d, --dname <DN>      证书主体（默认 CN=WeakNet, OU=QA, O=awu, ...）
      --validity <天数> 有效期天数（默认 10000，约 27 年；Google Play 要求不早于 2033 年到期）
  -h, --help            显示本帮助

密码来源（二选一）:
  1) 交互式输入两次
  2) 非交互：设置环境变量 KEY_STORE_PASSWORD 与（可选）KEY_PASSWORD

示例:
  ./scripts/gen_keystore.sh
  KEY_STORE_PASSWORD=xxx KEY_PASSWORD=xxx ./scripts/gen_keystore.sh --alias weaknet
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    -a|--alias)    ALIAS="$2"; shift 2 ;;
    -f|--file)     STORE_FILE="$2"; shift 2 ;;
    -d|--dname)    DNAME="$2"; shift 2 ;;
    --validity)    VALIDITY="$2"; shift 2 ;;
    -h|--help)     usage; exit 0 ;;
    *) echo "未知参数: $1" >&2; usage >&2; exit 2 ;;
  esac
done

if ! command -v keytool >/dev/null 2>&1; then
  echo "错误: 未找到 keytool。请安装 JDK 并确保其在 PATH 中。" >&2
  exit 1
fi

if [ -f "$KEY_PROPS" ] || [ -f "$STORE_FILE" ]; then
  echo "错误: 已存在 ${KEY_PROPS} 或 ${STORE_FILE}，为避免覆盖已有签名，脚本中止。" >&2
  echo "      确需重建请先手动删除这两个文件（注意：会丢失对已有应用的更新能力）。" >&2
  exit 1
fi

# 密码：优先环境变量，其次交互输入
STORE_PASS="${KEY_STORE_PASSWORD:-}"
KEY_PASS="${KEY_PASSWORD:-}"

if [ -z "$STORE_PASS" ]; then
  printf '请输入 keystore 密码（至少 6 位）: '
  read -r -s STORE_PASS
  echo
  printf '请再次输入以确认: '
  read -r -s STORE_PASS_CONFIRM
  echo
  if [ "$STORE_PASS" != "$STORE_PASS_CONFIRM" ]; then
    echo "错误: 两次输入的密码不一致。" >&2
    exit 1
  fi
fi

if [ "${#STORE_PASS}" -lt 6 ]; then
  echo "错误: 密码至少 6 位。" >&2
  exit 1
fi

# 未单独指定密钥密码时与 keystore 密码相同（PKCS12 的常见做法）
if [ -z "$KEY_PASS" ]; then
  KEY_PASS="$STORE_PASS"
fi

mkdir -p "$(dirname "$STORE_FILE")"

echo "正在生成 keystore: $STORE_FILE"
keytool -genkeypair \
  -v \
  -keystore "$STORE_FILE" \
  -storetype PKCS12 \
  -keyalg RSA \
  -keysize 2048 \
  -validity "$VALIDITY" \
  -alias "$ALIAS" \
  -dname "$DNAME" \
  -storepass "$STORE_PASS" \
  -keypass "$KEY_PASS"

# Gradle 在 android/app 模块目录下解析 storeFile，所以这里必须写「相对 android/app 的路径」，
# 只写文件名会被解析成 android/app/<文件名> 而找不到。
STORE_ABS="$(cd "$(dirname "$STORE_FILE")" && pwd)/$(basename "$STORE_FILE")"
STORE_REL="$(python3 -c 'import os,sys; print(os.path.relpath(sys.argv[1], sys.argv[2]))' \
  "$STORE_ABS" "$PROJECT_ROOT/android/app" 2>/dev/null || echo "$STORE_ABS")"

cat > "$KEY_PROPS" <<EOF
# Android 发布签名配置；本文件与 keystore 均不应提交到版本库。
# storeFile 是相对 android/app 的路径（Gradle 以该目录为基准解析）。
storePassword=$STORE_PASS
keyPassword=$KEY_PASS
keyAlias=$ALIAS
storeFile=$STORE_REL
EOF

chmod 600 "$KEY_PROPS"
chmod 600 "$STORE_FILE"

cat <<EOF

已生成:
  签名文件   : $STORE_FILE
  配置文件   : $KEY_PROPS

下一步:
  1. 立即离线备份 $STORE_FILE 与其中的两个密码（丢了就无法发布更新）
  2. 打包: ./scripts/build_apk.sh
EOF
