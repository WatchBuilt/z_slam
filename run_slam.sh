#!/usr/bin/env bash
# run_slam.sh
# ------------------------------------------------------------
# Build‑and‑run helper for the FAST‑LIVO2 Docker workflow
#
# 1. `git pull` to make sure the repo is up to date.
# 2. Builds the FAST‑LIVO2 image (re‑uses cache if nothing changed).
# 3. Removes every local image **except**
#      • the freshly‑built FAST‑LIVO2 image
#      • any image that the new one is based on (base layers stay)
#    and prunes build cache/dangling layers.
# 4. Runs SLAM on the supplied ROS bag (file or directory).
#
# Usage:
#   ./run_slam.sh  /path/to/bag   [--format pcd|ply|both]  [extra‑args…]
#
# The point‑cloud(s) will be dropped next to the bag as
#   <bag>_pointcloud.pcd   and/or   <bag>_pointcloud.ply
# ------------------------------------------------------------
set -euo pipefail

#— Config -----------------------------------------------------
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"          # root of this repo
DOCKERFILE_DIR="${REPO_DIR}/wb_fast_livo2"                        # contains Dockerfile
IMAGE_REPO="wb-fast-livo2"                                        # image repo name
IMAGE_TAG="latest"
IMAGE_NAME="${IMAGE_REPO}:${IMAGE_TAG}"
export DOCKER_BUILDKIT=1                                          # faster builds

#— 1. Update repo ---------------------------------------------
echo "[INFO] Pulling latest changes…"
#git -C "$REPO_DIR" pull --ff-only

#— 2. Build image ---------------------------------------------
echo "[INFO] Building Docker image ${IMAGE_NAME}…"
# remember every existing image for this repo
mapfile -t OLD_IMAGE_IDS < <(docker images "${IMAGE_REPO}" --format '{{.ID}}' || true)

docker build -t "${IMAGE_NAME}" "${DOCKERFILE_DIR}"

NEW_IMAGE_ID="$(docker images "${IMAGE_NAME}" --format '{{.ID}}' | head -n1)"
echo "[INFO] New image ID: ${NEW_IMAGE_ID}"

#— 3. Clean up old images & cache -----------------------------
echo "[INFO] Removing obsolete images…"
for IMG in "${OLD_IMAGE_IDS[@]}"; do
  [[ "${IMG}" != "${NEW_IMAGE_ID}" ]] && docker rmi -f "${IMG}" 2>/dev/null || true
done

echo "[INFO] Pruning dangling layers and build cache…"
docker image prune -f                                   # only dangling layers
docker builder prune -af                                # all unused build cache

#— 4. Run SLAM -----------------------------------------------
if [[ $# -lt 1 ]]; then
  echo "Usage: $0 <path_to_rosbag_or_directory> [--format pcd|ply|both] [extra‑args…]" >&2
  exit 1
fi

BAG_PATH="$(realpath "$1")"; shift                       # remaining args are passed through
BAG_DIR="$(dirname "${BAG_PATH}")"
BAG_FILE="$(basename "${BAG_PATH}")"
BAG_IN_CONTAINER="/data/${BAG_FILE}"
OUTPUT_BASE_HOST="${BAG_DIR}/${BAG_FILE%.*}_pointcloud"
OUTPUT_IN_CONTAINER="/data/output_pointcloud"            # container writes here

echo "[INFO] Running SLAM on ${BAG_PATH}…"
docker run --rm \
  -v "${BAG_DIR}:/data" \
  "${IMAGE_NAME}" \
  "${BAG_IN_CONTAINER}" "${OUTPUT_IN_CONTAINER}" "$@"

echo "[INFO] SLAM finished. Generated files:"
[[ -f "${OUTPUT_BASE_HOST}.pcd" ]] && echo "  • ${OUTPUT_BASE_HOST}.pcd"
[[ -f "${OUTPUT_BASE_HOST}.ply" ]] && echo "  • ${OUTPUT_BASE_HOST}.ply"
