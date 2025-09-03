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

#— 1. Update repo (skipped for cache efficiency) ------------
#echo "[INFO] Pulling latest changes…"
#git -C "$REPO_DIR" pull --ff-only

#— 2. Build image (only if not exists) -----------------------
if ! docker image inspect "${IMAGE_NAME}" >/dev/null 2>&1; then
  echo "[INFO] Building Docker image ${IMAGE_NAME}…"
  docker build -t "${IMAGE_NAME}" "${DOCKERFILE_DIR}"
else
  echo "[INFO] Using existing Docker image ${IMAGE_NAME}…"
fi

#— 3. Skip cleanup to preserve cache -------------------------
# echo "[INFO] Removing obsolete images…" 
# echo "[INFO] Pruning dangling layers and build cache…"

#— 4. Run SLAM -----------------------------------------------
if [[ $# -lt 1 ]]; then
  echo "Usage: $0 <path_to_rosbag_or_directory> [--format pcd|ply|both] [extra‑args…]" >&2
  exit 1
fi

BAG_PATH="$(realpath "$1")"; shift                       # remaining args are passed through
BAG_DIR="$(dirname "${BAG_PATH}")"
BAG_FILE="$(basename "${BAG_PATH}")"
BAG_IN_CONTAINER="/data/${BAG_FILE}"
OUTPUT_BASE_HOST="/home/slam/Desktop/point_clouds/${BAG_FILE%.*}_pointcloud"
OUTPUT_IN_CONTAINER="/data/output_pointcloud"            # container writes here

echo "[INFO] Running SLAM on ${BAG_PATH}…"
CONTAINER_NAME="slam_$(date +%s)"
docker run --name "$CONTAINER_NAME" \
  -v "${BAG_DIR}:/data" \
  -v "/home/slam/Desktop/point_clouds:/output" \
  -v "${REPO_DIR}/wb_fast_livo2/camera_pinhole.yaml:/opt/fastlivo/src/FAST-LIVO2/config/camera_pinhole.yaml:ro" \
  -v "${REPO_DIR}/wb_fast_livo2/mid360.yaml:/opt/fastlivo/src/FAST-LIVO2/config/mid360.yaml:ro" \
  -v "${REPO_DIR}/wb_fast_livo2/mapping_mid360.launch:/opt/fastlivo/src/FAST-LIVO2/launch/mapping_mid360.launch:ro" \
  "${IMAGE_NAME}" \
  "${BAG_IN_CONTAINER}" "/output/${BAG_FILE%.*}_pointcloud" "$@"

# Always try to extract PCD file regardless of container exit status  
echo "[INFO] SLAM process completed. Extracting PCD file..."
if docker ps -a --format "{{.Names}}" | grep -q "^$CONTAINER_NAME$"; then
  echo "[INFO] Found container $CONTAINER_NAME, attempting to copy PCD file..."
  if docker cp "$CONTAINER_NAME:/root/catkin_ws/src/FAST-LIVO2/Log/PCD/all_raw_points.pcd" "${OUTPUT_BASE_HOST}.pcd" 2>/dev/null; then
    echo "[SUCCESS] PCD file extracted to ${OUTPUT_BASE_HOST}.pcd"
    FILE_SIZE=$(stat -c%s "${OUTPUT_BASE_HOST}.pcd" 2>/dev/null || echo "0")
    POINTS=$(grep -o "POINTS [0-9]*" "${OUTPUT_BASE_HOST}.pcd" 2>/dev/null | cut -d' ' -f2 || echo "unknown")
    echo "  • File size: $(($FILE_SIZE / 1024 / 1024))MB"
    echo "  • Point count: $POINTS points"
  else
    echo "[WARN] Could not copy PCD file - SLAM may have failed or file not generated"
  fi
  docker rm "$CONTAINER_NAME" >/dev/null 2>&1
else
  echo "[ERROR] Container $CONTAINER_NAME not found after execution"
fi

echo "[INFO] Generated files:"
[[ -f "${OUTPUT_BASE_HOST}.pcd" ]] && echo "  • ${OUTPUT_BASE_HOST}.pcd"
[[ -f "${OUTPUT_BASE_HOST}.ply" ]] && echo "  • ${OUTPUT_BASE_HOST}.ply"
