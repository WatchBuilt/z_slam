# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

This repository contains a Dockerized implementation of FAST-LIVO2 SLAM (Simultaneous Localization and Mapping) for processing ROS bag files to generate point cloud maps. The system supports both ROS1 and ROS2 bag formats and can work with local files or S3 storage.

## Architecture

### Core Components

1. **FAST-LIVO2 SLAM Engine**: Located in Docker container, processes Livox LiDAR and IMU data
2. **Docker Build System**: Multi-stage build optimized for minimal runtime image
3. **Bag Processing Pipeline**: Automatic detection and conversion between ROS1/ROS2 formats
4. **Point Cloud Export**: Generates PCD and PLY formats with optional downsampling
5. **S3 Integration**: Built-in support for downloading/uploading from AWS S3

### Key Files

- `wb_fast_livo2/Dockerfile`: Multi-stage Docker build (builder + runtime)
- `wb_fast_livo2/bag_processor.py`: Main Python orchestrator for S3 operations and format conversion
- `wb_fast_livo2/process_bag.sh`: Bash script for SLAM processing and ROS bag playback
- `wb_fast_livo2/ros2_to_ros1_converter.py`: Converts ROS2 bags to ROS1 format
- `run_slam.sh`: Top-level build-and-run helper with automatic cleanup

## Common Commands

### Build the Docker Image
```bash
./wb_fast_livo2/build.sh
# or
docker build -t wb-fast-livo2:latest wb_fast_livo2/
```

### Run SLAM Processing

#### Quick Run (builds and runs)
```bash
./run_slam.sh /path/to/bag.bag --format both
```

#### Direct Docker Run
```bash
# Local files
docker run -v /path/to/bags:/data wb-fast-livo2:latest /data/mybag.bag /data/output.pcd

# S3 files (requires AWS credentials)
docker run -v ~/.aws:/root/.aws wb-fast-livo2:latest s3://bucket/mybag.bag s3://bucket/output.pcd
```

### Development Commands

#### Interactive Container Session
```bash
docker run -it --rm --privileged -v /path/to/bags:/data wb-fast-livo2:latest bash
```

#### View Docker Logs
```bash
docker logs <container-id>
```

## Processing Pipeline

1. **Input Detection**: Automatically detects ROS1 (.bag) or ROS2 (.mcap, .db3) formats
2. **Format Conversion**: ROS2 bags are converted to ROS1 using Python converter
3. **SLAM Processing**: FAST-LIVO2 processes the bag with roslaunch
4. **Point Cloud Generation**: Creates PCD file from accumulated LiDAR points
5. **Format Conversion**: Optional conversion to PLY format using Open3D
6. **Output Handling**: Saves locally or uploads to S3

## Required ROS Topics

The system expects these topics in the bag files:
- `/livox/lidar` - Livox LiDAR data
- `/livox/imu` - IMU data

## Docker Build Details

The Dockerfile uses a two-stage build:
1. **Builder Stage**: Compiles FAST-LIVO2, Sophus, livox_ros_driver2, and rpg_vikit
2. **Runtime Stage**: Minimal image with only runtime dependencies

Key optimizations:
- Sophus patched for C++ compatibility
- vikit_ros removed (not needed for headless operation)
- Python venv with rosbags, mcap-ros2-support, boto3, open3d
- Strip debug symbols from compiled binaries

## S3 Integration

The system supports S3 operations via boto3:
- Custom endpoint support via `AWS_S3_ENDPOINT_URL` environment variable
- Automatic detection of S3 paths (s3://bucket/key format)
- Directory and single file downloads
- Batch uploads for multiple output formats

## API Integration

Optional backend notification via REST API:
- Scan ID and API token parameters
- Status updates (success/error)
- Webhook to `https://api.wbuilt.eu/api/scans/{scan_id}/`

## Point Cloud Processing

- Voxel grid downsampling with configurable voxel size
- Open3D-based format conversion (PCD ↔ PLY)
- Point count reporting in processing logs

## Important Notes

- The system uses ROS Noetic (ROS1) internally
- ROS2 bags are converted to ROS1 for processing
- Default voxel size for downsampling: 0.05
- Build uses 8 cores by default (configurable via MAKE_CORES)
- Container runs with pyenv for Python 3.12.3 environment