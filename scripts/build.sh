#!/usr/bin/env bash
# 打包开心小鹤 Rime 方案到 dist/rime-hpyhe.zip（zip 内顶层目录为 rime-hpyhe/）
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
PACKAGE_NAME="${PACKAGE_NAME:-rime-hpyhe}"
ZIP_LEVEL="${ZIP_LEVEL:-9}"
STAGE_PARENT="$DIST_DIR/.stage"
STAGE_DIR="$STAGE_PARENT/$PACKAGE_NAME"
ZIP_PATH="$DIST_DIR/$PACKAGE_NAME.zip"

if [[ ! "$ZIP_LEVEL" =~ ^[0-9]$ ]]; then
  echo "ZIP_LEVEL 必须是 0-9，当前: $ZIP_LEVEL" >&2
  exit 1
fi

for tool in rsync zip; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "错误: 未找到 $tool" >&2
    exit 1
  fi
done

cleanup_on_error() {
  rm -rf "$STAGE_PARENT" "$ZIP_PATH"
}
trap cleanup_on_error ERR

rm -rf "$STAGE_PARENT" "$ZIP_PATH"
mkdir -p "$STAGE_DIR"

rsync -a \
  --exclude='/.*' \
  --exclude='.DS_Store' \
  --exclude='__MACOSX/' \
  --exclude='/Makefile' \
  --exclude='/scripts/' \
  --exclude='/dist/' \
  --exclude='/docs/' \
  --exclude='build/' \
  --exclude='sync/' \
  --exclude='snapshots/' \
  --include='/README.md' \
  --include='/CHANGELOG.md' \
  --exclude='*.md' \
  --exclude='/installation.yaml' \
  --exclude='/user.yaml' \
  --exclude='*.userdb' \
  --exclude='*.userdb.*' \
  --exclude='*.log' \
  --exclude='*.pid' \
  "$ROOT_DIR/" "$STAGE_DIR/"

# 防呆：确认核心方案文件确实进入了发布包
for required in flypy.schema.yaml default.custom.yaml opencc/s2t.json; do
  if [[ ! -f "$STAGE_DIR/$required" ]]; then
    echo "错误: 打包目录缺少必要文件 $required" >&2
    exit 1
  fi
done

# 防呆：确认没有混入本地杂项、用户配置和构建产物
for forbidden in gh-refresh.pid installation.yaml user.yaml dist build sync snapshots; do
  if [[ -e "$STAGE_DIR/$forbidden" ]]; then
    echo "错误: 打包目录混入不应发布的文件 $forbidden" >&2
    exit 1
  fi
done

if find "$STAGE_DIR" -type f \( -name '*.userdb' -o -name '*.userdb.*' -o -name '*.log' -o -name '*.pid' \) | grep -q .; then
  echo "错误: 打包目录混入用户数据或日志文件" >&2
  exit 1
fi

unexpected_md="$(cd "$STAGE_DIR" && find . -type f -name '*.md' ! -path './README.md' ! -path './CHANGELOG.md' -print)"
if [[ -n "$unexpected_md" ]]; then
  echo "错误: 打包目录只应包含 README.md 和 CHANGELOG.md，发现: $unexpected_md" >&2
  exit 1
fi

(
  cd "$STAGE_PARENT"
  zip -r "-$ZIP_LEVEL" -q "$ZIP_PATH" "$PACKAGE_NAME"
)

rm -rf "$STAGE_PARENT"
trap - ERR
echo "打包完成: $ZIP_PATH"
