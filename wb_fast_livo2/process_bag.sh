#!/bin/bash
# process_bag.sh: Process a ROS bag file with FAST-LIVO2
# - Automatically detects if it's a ROS1 or ROS2 bag
# - Converts ROS2 bags to ROS1 if needed
# - Runs FAST-LIVO2 and rosbag play
# - Copies the resulting point cloud files (PCD and/or PLY) to the specified output directory

set -e

# Use venv directly
export PATH="/opt/venv/bin:$PATH"
# Add ROS Python packages to PYTHONPATH for message definitions
export PYTHONPATH="/opt/fastlivo/lib/python3/dist-packages:/opt/ros/noetic/lib/python3/dist-packages:${PYTHONPATH}"

# Source ROS1 environment
source /opt/ros/noetic/setup.bash
source /opt/fastlivo/setup.bash
# Set catkin workspace path for message definitions
export CATKIN_WS=/opt/fastlivo
# CRITICAL: Add source directory to ROS_PACKAGE_PATH so rospack can find fast_livo
export ROS_PACKAGE_PATH="/opt/fastlivo/src:$ROS_PACKAGE_PATH"
# CRITICAL: Add ROS library path so executable can find core ROS libraries
export LD_LIBRARY_PATH="/opt/ros/noetic/lib:/opt/fastlivo/lib:/usr/local/lib:$LD_LIBRARY_PATH"

# Set ROS logging to debug level and output to console
export ROSCONSOLE_CONFIG_FILE=""
export ROSCONSOLE_FORMAT='[${severity}] [${time}] ${node}: ${message}'
export ROS_CONSOLE_OUTPUT=screen
export ROSCONSOLE_STDOUT_LINE_BUFFERED=1
export ROSCONSOLE_MIN_SEVERITY=DEBUG

# Directories
FAST_LIVO_DIR="/root/catkin_ws/src/FAST-LIVO2"
PCD_DIR="${FAST_LIVO_DIR}/Log/PCD"
PYTHON_CMD="python"
CONVERTER_SCRIPT="/root/ros2_to_ros1_converter.py"

# Default output format
OUTPUT_FORMAT="both"

# Function to display usage
show_help() {
    echo "Usage: $0 /path/to/bag [/path/to/output] [options]"
    echo ""
    echo "Options:"
    echo "  --format FORMAT    Output format: pcd, ply, or both (default: both)"
    echo "  --help             Show this help message and exit"
    echo ""
    echo "Examples:"
    echo "  $0 /data/mybag.bag /data/output.pcd"
    echo "  $0 /data/mybag.bag /data/output.ply --format ply"
    echo "  $0 /data/mybag --format both"
    echo ""
    echo "Notes:"
    echo "  - If the output path is not provided, the result will be saved in the same directory as the input"
    echo "  - The output format can be pcd, ply, or both (default)"
}

# Function to convert PCD to PLY using Open3D
convert_pcd_to_ply() {
    local pcd_path="$1"
    local ply_path="${pcd_path%.pcd}.ply"

    echo "Converting PCD to PLY: $pcd_path -> $ply_path"

    # Use Python with Open3D for conversion
    $PYTHON_CMD -c "
import open3d as o3d
import os

# Read the PCD file
print(f'Reading PCD file: {os.path.basename(\"$pcd_path\")}')
point_cloud = o3d.io.read_point_cloud('$pcd_path')

# Write to PLY
print(f'Writing PLY file: {os.path.basename(\"$ply_path\")}')
o3d.io.write_point_cloud('$ply_path', point_cloud)

print(f'Successfully converted PCD to PLY with Open3D')
"

    if [ -f "$ply_path" ]; then
        echo "Successfully converted PCD to PLY"
        return 0
    else
        echo "Failed to convert PCD to PLY"
        return 1
    fi
}

# Function to cleanup on exit or error
cleanup() {
    echo "Cleaning up..."
    # Kill any running processes
    if [ -n "$MAPPING_PID" ]; then
        echo "Killing MAPPING_PID: $MAPPING_PID"
        kill -SIGINT $MAPPING_PID 2>/dev/null || true
    fi

    echo "Killing any rosmaster processes"
    killall -9 rosmaster 2>/dev/null || true

    # Remove temporary files
    if [ -n "$TEMP_ROS1_BAG" ]; then
        echo "Removing temporary ROS1 bag: $TEMP_ROS1_BAG"
        rm -f "$TEMP_ROS1_BAG" 2>/dev/null || true
    fi

    echo "Cleanup complete"
}

# Set trap for cleanup
trap cleanup EXIT

# Kill any existing ROS master
echo "Killing any existing rosmaster processes"
killall -9 rosmaster 2>/dev/null || true

# Start a new ROS master
echo "Starting roscore"
roscore &
ROSCORE_PID=$!
echo "Roscore started with PID: $ROSCORE_PID"

# Give it time to start
echo "Waiting for roscore to initialize"
sleep 3
echo "Roscore should be ready now"

# Function to detect bag type (ROS1 or ROS2)
detect_bag_type() {
    local bag_path="$1"
    echo "Detecting bag type for: $bag_path"

    # Check if it's a directory (likely ROS2) or file (likely ROS1)
    if [ -d "$bag_path" ]; then
        echo "Bag path is a directory, checking for ROS2 bag formats"

        # Check for mcap files (ROS2)
        if find "$bag_path" -name "*.mcap" -print -quit | grep -q .; then
            echo "Found MCAP files in directory, bag type: ros2_mcap"
            # Only return the actual bag type, no debug output
            echo "ros2_mcap"
            return
        fi

        # Check for db3 files (ROS2)
        if find "$bag_path" -name "*.db3" -print -quit | grep -q .; then
            echo "Found DB3 files in directory, bag type: ros2_db3"
            echo "ros2_db3"
            return
        fi

        # If we have a metadata.yaml file, it's likely a ROS2 bag
        if [ -f "${bag_path}/metadata.yaml" ]; then
            echo "Found metadata.yaml, bag type: ros2"
            echo "ros2"
            return
        fi

        echo "Directory doesn't contain known ROS2 bag formats"
    else
        echo "Bag path is a file, checking if it's a ROS1 bag"
        # If it's a file, check if it's a ROS1 bag
        file "$bag_path"
        if file "$bag_path" | grep -q "bag"; then
            echo "File appears to be a ROS1 bag"
            echo "ros1"
            return
        fi
        echo "File doesn't appear to be a ROS1 bag"
    fi

    # If we're unsure, assume it's ROS2
    echo "Unable to confidently determine bag type, assuming: unknown"
    echo "unknown"
}

# Function to convert a ROS2 bag to ROS1
convert_to_ros1() {
    local ros2_bag_path="$1"
    local ros1_bag_path="$2"

    echo "Converting ROS2 bag to ROS1 format..."
    echo "Input path: $ros2_bag_path"
    echo "Output path: $ros1_bag_path"

    # List the contents of the ROS2 bag for debugging
    echo "Bag contents:"
    if [ -d "$ros2_bag_path" ]; then
        ls -la "$ros2_bag_path"
        if [ -f "${ros2_bag_path}/metadata.yaml" ]; then
            echo "metadata.yaml contents:"
            cat "${ros2_bag_path}/metadata.yaml"
        fi
    fi

    # Run the converter with verbose output
    $PYTHON_CMD -c "
import sys
print(f'Python version: {sys.version}')
print(f'Python path: {sys.executable}')
"
    echo "Running converter script:"
    echo "$PYTHON_CMD $CONVERTER_SCRIPT --input \"$ros2_bag_path\" --output \"$ros1_bag_path\""
    $PYTHON_CMD $CONVERTER_SCRIPT --input "$ros2_bag_path" --output "$ros1_bag_path"

    # Verify the conversion worked
    if [ ! -f "$ros1_bag_path" ]; then
        echo "Error: Conversion failed. Could not find output ROS1 bag file."
        echo "Checking if there were any files created in the output directory:"
        ls -la "$(dirname "$ros1_bag_path")"
        exit 1
    fi

    echo "Conversion complete. Output bag size:"
    du -h "$ros1_bag_path"
    file "$ros1_bag_path"
}

# Function to run FAST-LIVO2 and play the bag
run_mapping_and_play_bag() {
    local bag_file="$1"
    local output_base="$2"
    local format="$3"

    echo "==============================================="
    echo "MAPPING AND PLAY BAG"
    echo "Bag file: $bag_file"
    echo "Output base: $output_base"
    echo "Format: $format"
    echo "==============================================="

    # Make sure the output directory exists
    mkdir -p "$(dirname "$output_base")"
    echo "Created output directory: $(dirname "$output_base")"

    echo "Starting FAST-LIVO2 mapping..."

    # Make sure the PCD directory exists and is empty
    mkdir -p "$PCD_DIR"
    rm -f "$PCD_DIR"/*.pcd
    echo "Cleared PCD directory: $PCD_DIR"

    # Print all topics in the bag for debugging
    echo "Bag topics:"
    rosbag info "$bag_file"

    # Start FAST-LIVO2 in the background with output going to console
    echo "Launching FAST-LIVO2 with mapping_mid360.launch"
    roslaunch /opt/fastlivo/src/FAST-LIVO2/launch/mapping_mid360.launch &
    MAPPING_PID=$!
    echo "FAST-LIVO2 launched with PID: $MAPPING_PID"

    # Wait for FAST-LIVO2 to initialize
    echo "Waiting for FAST-LIVO2 to initialize (5 seconds)"
    sleep 5

    # Check if the process is still running
    if ! ps -p $MAPPING_PID > /dev/null; then
        echo "Error: FAST-LIVO2 failed to start."
        exit 1
    fi
    echo "FAST-LIVO2 is running"

    echo "Playing ROS bag..."
    # Play the bag file
    rosbag play "$bag_file"
    echo "Finished playing ROS bag."

    # Wait a moment to ensure all processing is done
    echo "Waiting for processing to complete (3 seconds)"
    sleep 3

    # Kill the FAST-LIVO2 process gracefully
    echo "Stopping FAST-LIVO2..."
    kill -SIGINT $MAPPING_PID

    # Wait for FAST-LIVO2 to finish processing and save PCD files
    echo "Waiting for FAST-LIVO2 to finish"
    wait $MAPPING_PID || true

    # Wait a bit to ensure files are saved
    echo "Waiting for files to be saved (3 seconds)"
    sleep 3

    # Set paths for output files
    local pcd_output="${output_base%.ply}"
    if [[ "$pcd_output" != *".pcd" ]]; then
        pcd_output="${pcd_output}.pcd"
    fi

    local ply_output="${output_base%.pcd}"
    if [[ "$ply_output" != *".ply" ]]; then
        ply_output="${ply_output}.ply"
    fi

    echo "Output file paths:"
    echo "  PCD: $pcd_output"
    echo "  PLY: $ply_output"

    # List generated files
    echo "Files in PCD directory:"
    ls -la "$PCD_DIR"

    # Check if PCD files were created
    if [ -f "${PCD_DIR}/all_raw_points.pcd" ]; then
        echo "Raw PCD file was generated at: ${PCD_DIR}/all_raw_points.pcd"

        # Print file size
        echo "PCD file size:"
        du -h "${PCD_DIR}/all_raw_points.pcd"

        # Count points (rough estimate from the file)
        points_count=$(grep "POINTS" "${PCD_DIR}/all_raw_points.pcd" | awk '{print $2}')
        echo "Point count from PCD header: $points_count"

        echo "PCD file generated successfully."

        # Create output files based on requested format
        if [[ "$format" == "pcd" || "$format" == "both" ]]; then
            echo "Copying PCD file to output location: $pcd_output"
            cp "${PCD_DIR}/all_raw_points.pcd" "$pcd_output"
            echo "Copied PCD file to $pcd_output"
        fi

        if [[ "$format" == "ply" || "$format" == "both" ]]; then
            echo "Converting PCD to PLY and saving to: $ply_output"
            convert_pcd_to_ply "${PCD_DIR}/all_raw_points.pcd" "$ply_output"
            echo "Created PLY file at $ply_output"
        fi
    else
        echo "Error: PCD file was not generated at expected location: ${PCD_DIR}/all_raw_points.pcd"
        echo "Checking for any PCD files in the directory:"
        find "$PCD_DIR" -name "*.pcd"
        exit 1
    fi
}

# Main processing function
process_bag() {
    echo "==============================================="
    echo "FAST-LIVO2 BAG PROCESSOR"
    echo "==============================================="
    echo "Starting processing with arguments: $@"

    # Parse arguments
    local input_bag=""
    local output_path=""
    local i=1

    echo "Parsing command line arguments"
    while [[ $i -le $# ]]; do
        arg="${!i}"
        echo "Processing argument $i: $arg"

        if [[ "$arg" == "--help" ]]; then
            echo "Help flag detected"
            show_help
            exit 0
        elif [[ "$arg" == "--format" ]]; then
            i=$((i+1))
            if [[ $i -le $# ]]; then
                OUTPUT_FORMAT="${!i}"
                echo "Format specified: $OUTPUT_FORMAT"
                if [[ "$OUTPUT_FORMAT" != "pcd" && "$OUTPUT_FORMAT" != "ply" && "$OUTPUT_FORMAT" != "both" ]]; then
                    echo "Error: Invalid format. Must be pcd, ply, or both."
                    exit 1
                fi
            else
                echo "Error: --format requires an argument."
                exit 1
            fi
        elif [[ -z "$input_bag" ]]; then
            input_bag="$arg"
            echo "Input bag path: $input_bag"
        elif [[ -z "$output_path" ]]; then
            output_path="$arg"
            echo "Output path: $output_path"
        fi

        i=$((i+1))
    done

    if [[ -z "$input_bag" ]]; then
        echo "Error: Input bag path is required."
        show_help
        exit 1
    fi

    local input_dir=$(dirname "$input_bag")
    local bag_name=$(basename "$input_bag")
    echo "Input directory: $input_dir"
    echo "Bag name: $bag_name"

    # If output_path is not provided, create a default name
    if [[ -z "$output_path" ]]; then
        # Remove .bag extension if present for the output name
        local base_name="${bag_name%.bag}"
        echo "Base name (without .bag): $base_name"

        # Choose appropriate extension based on format
        if [[ "$OUTPUT_FORMAT" == "ply" ]]; then
            output_path="${input_dir}/${base_name}_result.ply"
        else
            output_path="${input_dir}/${base_name}_result.pcd"
        fi
        echo "Generated default output path: $output_path"
    fi

    echo "Processing bag: $input_bag"
    echo "Output will be saved to: $output_path (format: $OUTPUT_FORMAT)"

    # Detect bag type - FIX: Capture only the last line which contains just the bag type
    echo "Detecting bag type"
    # Get full output for logging
    local full_bag_type_output=$(detect_bag_type "$input_bag")
    echo "Bag type detection output: $full_bag_type_output"

    # Extract only the last line for the actual bag type
    local bag_type=$(echo "$full_bag_type_output" | tail -n 1)
    echo "Detected bag type (actual value): $bag_type"

    # Process based on bag type
    case "$bag_type" in
        ros1)
            # ROS1 bag, use directly
            echo "Using ROS1 bag directly."
            run_mapping_and_play_bag "$input_bag" "$output_path" "$OUTPUT_FORMAT"
            ;;
        ros2|ros2_mcap|ros2_db3|unknown)
            # ROS2 bag or unknown format, try to convert
            echo "Converting ROS2/unknown bag to ROS1 format: $bag_type"
            TEMP_ROS1_BAG="/tmp/converted_ros1.bag"
            echo "Temporary ROS1 bag path: $TEMP_ROS1_BAG"
            convert_to_ros1 "$input_bag" "$TEMP_ROS1_BAG"
            run_mapping_and_play_bag "$TEMP_ROS1_BAG" "$output_path" "$OUTPUT_FORMAT"
            # Cleanup is handled by trap
            ;;
        *)
            echo "Error: Unsupported bag type: $bag_type"
            exit 1
            ;;
    esac

    # Print summary information
    echo "==============================================="
    echo "PROCESSING COMPLETE"
    echo "==============================================="

    if [[ "$OUTPUT_FORMAT" == "pcd" ]]; then
        echo "Processing complete. PCD file saved to: ${output_path%.ply}.pcd"
    elif [[ "$OUTPUT_FORMAT" == "ply" ]]; then
        echo "Processing complete. PLY file saved to: ${output_path%.pcd}.ply"
    else
        echo "Processing complete. Files saved to:"
        echo "  PCD: ${output_path%.ply}"
        echo "  PLY: ${output_path%.pcd}"
    fi
}

# Execute main function with all arguments
echo "Starting process_bag script"
process_bag "$@"
echo "process_bag script completed"
