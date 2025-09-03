#!/bin/bash
# Docker entrypoint script for FAST-LIVO2 with automatic bag processing
# Enhanced with S3 endpoint support, PLY conversion, and backend API notification
set -e

# Source ROS1 environment
source /opt/ros/noetic/setup.bash
source /opt/fastlivo/setup.bash
# Set catkin workspace path for message definitions
export CATKIN_WS=/opt/fastlivo

# Use venv directly
export PATH="/opt/venv/bin:$PATH"
# Add ROS Python packages to PYTHONPATH for message definitions
export PYTHONPATH="/opt/fastlivo/lib/python3/dist-packages:/opt/ros/noetic/lib/python3/dist-packages:${PYTHONPATH}"

# Check if we're running with custom S3 endpoint
if [ "$1" == "--s3-endpoint" ] || [ "$1" == "-e" ]; then
    export AWS_S3_ENDPOINT_URL="$2"
    echo "Using custom S3 endpoint: $AWS_S3_ENDPOINT_URL"
    shift 2
fi

# Check if we're running the Python bag processor with input and output paths
if [ $# -ge 2 ] && { [[ "$1" == /* ]] || [[ "$1" == s3://* ]]; } && { [[ "$2" == /* ]] || [[ "$2" == s3://* ]]; }; then
    # Process additional arguments
    FORMAT="both"
    EXTRA_ARGS=""
    SCAN_ID=""
    API_TOKEN=""
    DOWNSAMPLE_PATH=""
    DOWNSAMPLE_VOXEL_SIZE="0.05"

    # Process all remaining arguments
    i=3
    while [ $i -le $# ]; do
        arg="${!i}"
        case "$arg" in
            --format|-f)
                i=$((i+1))
                FORMAT="${!i}"
                ;;
            --endpoint|-e)
                i=$((i+1))
                export AWS_S3_ENDPOINT_URL="${!i}"
                EXTRA_ARGS="$EXTRA_ARGS --endpoint ${!i}"
                ;;
            --debug|-d)
                EXTRA_ARGS="$EXTRA_ARGS --debug"
                ;;
            --scan_id)
                i=$((i+1))
                SCAN_ID="${!i}"
                EXTRA_ARGS="$EXTRA_ARGS --scan_id ${!i}"
                ;;
            --api_token)
                i=$((i+1))
                API_TOKEN="${!i}"
                EXTRA_ARGS="$EXTRA_ARGS --api_token ${!i}"
                ;;
            --downsample_point_cloud_path)
                i=$((i+1))
                DOWNSAMPLE_PATH="${!i}"
                EXTRA_ARGS="$EXTRA_ARGS --downsample_point_cloud_path ${!i}"
                ;;
            --downsample_voxel_size)
                i=$((i+1))
                DOWNSAMPLE_VOXEL_SIZE="${!i}"
                EXTRA_ARGS="$EXTRA_ARGS --downsample_voxel_size ${!i}"
                ;;
            *)
                echo "Unknown argument: $arg"
                ;;
        esac
        i=$((i+1))
    done

    echo "Automatic mode: Processing bag at $1 with output to $2 in format $FORMAT"
    if [ -n "$SCAN_ID" ] && [ -n "$API_TOKEN" ]; then
        echo "Backend API notification enabled: scan_id=$SCAN_ID"
    fi

    if [ -n "$DOWNSAMPLE_PATH" ]; then
        echo "Point cloud downsampling enabled: output to $DOWNSAMPLE_PATH with voxel size $DOWNSAMPLE_VOXEL_SIZE"
    fi

    python /root/bag_processor.py "$1" "$2" --format "$FORMAT" $EXTRA_ARGS
    exit 0
fi

# If no valid path or special commands, show help
cat << 'EOF'
FAST-LIVO2 Bag Processor
Usage:
 1. Process with local/S3 input and output paths:
    docker run -it -v /path/to/bag:/data [IMAGE] bash
    # Then inside the container:
    python /root/bag_processor.py /data/bag_file_or_directory /data/output_file
    python /root/bag_processor.py s3://bucket/path/to/bag s3://bucket/path/to/output_file --format ply --downsample_point_cloud_path s3://bucket/downsampled --downsample_voxel_size 0.05

Environment Variables:
 AWS_ACCESS_KEY_ID - AWS access key
 AWS_SECRET_ACCESS_KEY - AWS secret key
 AWS_DEFAULT_REGION - AWS region (default: us-east-1)
 AWS_S3_ENDPOINT_URL - Custom S3 endpoint URL

This container will:
1. Detect if the bag is ROS1 or ROS2 format
2. Convert ROS2 bags to ROS1 if needed
3. Run FAST-LIVO2 with the bag data
4. Save the resulting point cloud file(s) to the specified output location
   (Both PCD and PLY formats by default)
5. Optionally downsample the point cloud and save to another location
6. Notify a backend API when processing is complete (if --scan_id and --api_token are provided) -v /path/to/local:/data [IMAGE] /data/bag_file_or_directory /data/output_file
    docker run [IMAGE] s3://bucket/path/to/bag /data/output_file
    docker run [IMAGE] /data/bag_file_or_directory s3://bucket/path/to/output_file
    docker run [IMAGE] s3://bucket/path/to/bag s3://bucket/path/to/output_file

 2. Specify output format (default: both PCD and PLY):
    docker run [IMAGE] /data/bag_file_or_directory /data/output_file --format pcd
    docker run [IMAGE] /data/bag_file_or_directory /data/output_file --format ply
    docker run [IMAGE] /data/bag_file_or_directory /data/output_file --format both

 3. Custom S3 endpoint:
    docker run [IMAGE] --s3-endpoint https://custom-s3.example.com s3://bucket/path/to/bag s3://bucket/path/to/output_file
    docker run [IMAGE] /data/bag s3://bucket/output --endpoint https://custom-s3.example.com

 4. Backend API notification:
    docker run [IMAGE] /data/bag /data/output --scan_id 3 --api_token abc
    docker run [IMAGE] s3://bucket/bag s3://bucket/output --scan_id 3 --api_token abc

 5. Point cloud downsampling:
    docker run [IMAGE] /data/bag /data/output --downsample_point_cloud_path s3://bucket/downsampled --downsample_voxel_size 0.05
    docker run [IMAGE] s3://bucket/bag s3://bucket/output --downsample_point_cloud_path s3://bucket/downsampled

 6. Manual processing:
    docker run
