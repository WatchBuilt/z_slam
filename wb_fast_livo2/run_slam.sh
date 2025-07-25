#!/bin/bash
# run_slam.sh - Process ROS2 bag with FAST-LIVO2 SLAM and save point cloud next to the bag
# Usage: ./run_slam.sh /path/to/rosbag2_directory

set -e

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Function to print colored output
print_info() {
    echo -e "${GREEN}[INFO]${NC} $1"
}

print_warn() {
    echo -e "${YELLOW}[WARN]${NC} $1"
}

print_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# Check if input path is provided
if [ -z "$1" ]; then
    print_error "Usage: $0 <path_to_rosbag2_directory>"
    print_info "Example: $0 /home/user/rosbag2_2024_01_01-10_30_45"
    exit 1
fi

INPUT_BAG_PATH="$1"

# Validate input path
if [ ! -d "$INPUT_BAG_PATH" ] && [ ! -f "$INPUT_BAG_PATH" ]; then
    print_error "Input path does not exist: $INPUT_BAG_PATH"
    exit 1
fi

# Get absolute path
INPUT_BAG_PATH=$(realpath "$INPUT_BAG_PATH")
print_info "Processing ROS2 bag: $INPUT_BAG_PATH"

# Determine output path (next to the input bag)
if [ -d "$INPUT_BAG_PATH" ]; then
    # It's a directory - use directory name
    BAG_DIR="$INPUT_BAG_PATH"
    BAG_NAME=$(basename "$INPUT_BAG_PATH")
else
    # It's a file - use parent directory and filename
    BAG_DIR=$(dirname "$INPUT_BAG_PATH")
    BAG_NAME=$(basename "$INPUT_BAG_PATH" .bag)
fi

OUTPUT_BASE="$BAG_DIR/${BAG_NAME}_pointcloud"
print_info "Output will be saved as: ${OUTPUT_BASE}.pcd and ${OUTPUT_BASE}.ply"

# Docker container name
CONTAINER_NAME="wb_fast_livo2"

# Check if Docker container exists and is running
print_info "Checking Docker container status..."
if ! docker ps --format "table {{.Names}}" | grep -q "^${CONTAINER_NAME}$"; then
    if docker ps -a --format "table {{.Names}}" | grep -q "^${CONTAINER_NAME}$"; then
        print_warn "Container $CONTAINER_NAME exists but is not running. Starting it..."
        docker start "$CONTAINER_NAME"
        sleep 2
    else
        print_error "Docker container '$CONTAINER_NAME' not found."
        print_info "Please make sure the container is created and running."
        print_info "You may need to run: docker compose up -d $CONTAINER_NAME"
        exit 1
    fi
fi

# Verify container is now running
if ! docker ps --format "table {{.Names}}" | grep -q "^${CONTAINER_NAME}$"; then
    print_error "Failed to start container $CONTAINER_NAME"
    exit 1
fi

print_info "Container $CONTAINER_NAME is running"

# Create mount point in container
MOUNT_DIR="/data"
print_info "Setting up data mount in container..."

# Copy the bag to the container
print_info "Copying ROS2 bag to container..."
docker cp "$INPUT_BAG_PATH" "${CONTAINER_NAME}:${MOUNT_DIR}/"

# Get the bag name in the container
BAG_NAME_IN_CONTAINER=$(basename "$INPUT_BAG_PATH")
BAG_PATH_IN_CONTAINER="${MOUNT_DIR}/${BAG_NAME_IN_CONTAINER}"
OUTPUT_PATH_IN_CONTAINER="${MOUNT_DIR}/output_pointcloud"

print_info "Starting SLAM processing..."
print_info "This may take several minutes depending on bag size..."

# Run the SLAM processing
if docker exec "$CONTAINER_NAME" python /root/bag_processor.py "$BAG_PATH_IN_CONTAINER" "$OUTPUT_PATH_IN_CONTAINER" --format both; then
    print_info "SLAM processing completed successfully!"
    
    # Copy the results back
    print_info "Copying results back to host..."
    
    # Copy PCD file
    if docker exec "$CONTAINER_NAME" test -f "${OUTPUT_PATH_IN_CONTAINER}.pcd"; then
        docker cp "${CONTAINER_NAME}:${OUTPUT_PATH_IN_CONTAINER}.pcd" "${OUTPUT_BASE}.pcd"
        print_info "PCD file saved: ${OUTPUT_BASE}.pcd"
    else
        print_warn "PCD file not found in container"
    fi
    
    # Copy PLY file
    if docker exec "$CONTAINER_NAME" test -f "${OUTPUT_PATH_IN_CONTAINER}.ply"; then
        docker cp "${CONTAINER_NAME}:${OUTPUT_PATH_IN_CONTAINER}.ply" "${OUTPUT_BASE}.ply"
        print_info "PLY file saved: ${OUTPUT_BASE}.ply"
    else
        print_warn "PLY file not found in container"
    fi
    
    # Cleanup container files
    print_info "Cleaning up container files..."
    docker exec "$CONTAINER_NAME" rm -rf "$BAG_PATH_IN_CONTAINER" "${OUTPUT_PATH_IN_CONTAINER}.pcd" "${OUTPUT_PATH_IN_CONTAINER}.ply" 2>/dev/null || true
    
    print_info "✅ Processing complete! Point cloud files saved next to the input bag."
    
else
    print_error "SLAM processing failed!"
    
    # Cleanup on failure
    docker exec "$CONTAINER_NAME" rm -rf "$BAG_PATH_IN_CONTAINER" 2>/dev/null || true
    exit 1
fi