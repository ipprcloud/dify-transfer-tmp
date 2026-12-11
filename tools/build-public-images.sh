#!/usr/bin/env bash
# 在服务器上用"公网基础镜像"构建 365preview 的 api / web，并装进 containerd。
# 不需要 Docker 守护进程，只用 buildah + podman + nerdctl。
#
# 用法（在解压后的 dify 源码根目录执行）：
#   ./build-public-images.sh            # 构建 + 装载
#   ./build-public-images.sh --build-only
set -euo pipefail

TOOL_DIR="$(cd "$(dirname "$0")" && pwd)"
SRC_ROOT="${DIFY_ROOT:-$(pwd)}"
API_DIR="$SRC_ROOT/api"
WEB_DIR="$SRC_ROOT/web"
WEB_DOCKERFILE="$TOOL_DIR/Dockerfile.web.public"

API_BASE="${API_BASE:-langgenius/dify-api:1.13.3}"
UV_INDEX="${UV_INDEX_URL:-https://pypi.tuna.tsinghua.edu.cn/simple}"
BASE_PATH="${NEXT_PUBLIC_BASE_PATH:-/365preview}"

API_TAG="harbor.ge.cn/gdios/dify/dify-api:1.13.4.20260818144837_mix"
WEB_TAG="harbor.ge.cn/gdios/dify/dify-web:1.13.4.20260713173053_mix"

BUILD_ONLY=0
[[ "${1:-}" == "--build-only" ]] && BUILD_ONLY=1

log(){ printf '\033[0;36m[%s]\033[0m %s\n' "$(date +%H:%M:%S)" "$*"; }
die(){ printf '\033[0;31m[fail]\033[0m %s\n' "$*" >&2; exit 1; }

command -v buildah >/dev/null || die "buildah 未安装：dnf install -y podman buildah"
command -v podman  >/dev/null || die "podman 未安装：dnf install -y podman buildah"
[[ -d "$API_DIR" ]] || die "找不到 $API_DIR，请在解压后的 dify 根目录运行"
[[ -d "$WEB_DIR" ]] || die "找不到 $WEB_DIR"
[[ -f "$WEB_DOCKERFILE" ]] || die "找不到 $WEB_DOCKERFILE（把 deployment/tools 一起拷过去）"

log "拉取 api 基础镜像 ${API_BASE}"
buildah pull --arch amd64 "$API_BASE" || die "拉取 ${API_BASE} 失败"

log "构建 api -> ${API_TAG}"
buildah bud --arch amd64 \
  --build-arg BASE_IMAGE="$API_BASE" \
  --build-arg UV_INDEX_URL="$UV_INDEX" \
  -t "$API_TAG" \
  -f "$API_DIR/Dockerfile.community" \
  "$API_DIR"

log "构建 web（basePath=${BASE_PATH}）-> ${WEB_TAG}"
buildah bud --arch amd64 \
  --build-arg NEXT_PUBLIC_BASE_PATH="$BASE_PATH" \
  -t "$WEB_TAG" \
  -f "$WEB_DOCKERFILE" \
  "$WEB_DIR"

log "镜像产出："
buildah images | grep -E 'dify-api|dify-web' || true

if [[ $BUILD_ONLY -eq 1 ]]; then
  log "--build-only，跳过装载"
  exit 0
fi

log "装载到 containerd（k8s.io 命名空间）"
podman save "$API_TAG" | nerdctl --namespace k8s.io load
podman save "$WEB_TAG" | nerdctl --namespace k8s.io load

log "确认："
nerdctl --namespace k8s.io images | grep -E 'dify-api|dify-web' || true

cat <<'EOF'

完成。下一步：
  cd docker
  ./deploy-k8s.sh preflight
  ./deploy-k8s.sh apply

注意：
  - 两个镜像都打成了 k8s 清单里引用的 tag，不需要 push 到 harbor
  - 预览栈只发布 NodePort 13260，线上 Dify 不受影响
EOF
