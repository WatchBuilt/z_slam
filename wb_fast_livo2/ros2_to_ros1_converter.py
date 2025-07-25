#!/usr/bin/env python3
"""
ROS2 to ROS1 Bag Converter for Livox LiDAR data.
This script converts ROS2 bag files (including mcap format) to ROS1 bag format.
"""

import os
import sys
import argparse
from pathlib import Path
from rosbags.convert import convert
from rosbags.typesys import get_types_from_msg, get_typestore, Stores

# Define the CustomPoint message in ROS 1 format
CUSTOM_POINT_MSG_ROS1 = """
uint32 offset_time
float32 x
float32 y
float32 z
uint8 reflectivity
uint8 tag
uint8 line
"""

# Define the CustomMsg message in ROS 1 format
CUSTOM_MSG_LIVOX_ROS1 = """
std_msgs/Header header # ROS standard message header
uint64 timebase # The time of first point
uint32 point_num # Total number of pointclouds
uint8 lidar_id # Lidar device id number
uint8[3] rsvd # Reserved use
livox_ros_driver2/CustomPoint[] points # Pointcloud data
"""

# Define the CustomPoint message in ROS 2 format
CUSTOM_POINT_MSG_ROS2 = """
uint32 offset_time
float32 x
float32 y
float32 z
uint8 reflectivity
uint8 tag
uint8 line
"""

# Define the CustomMsg message in ROS 2 format with correct ROS 2 namespacing
CUSTOM_MSG_LIVOX_ROS2 = """
std_msgs/msg/Header header # ROS standard message header
uint64 timebase # The time of first point
uint32 point_num # Total number of pointclouds
uint8 lidar_id # Lidar device id number
uint8[3] rsvd # Reserved use
livox_ros_driver2/msg/CustomPoint[] points # Pointcloud data
"""


def setup_typestores():
    """Setup and register custom message types for ROS1 and ROS2."""
    # Initialize the typestore for ROS 1 Noetic
    typestore_ros1 = get_typestore(Stores.ROS1_NOETIC)

    # Register the CustomPoint type in ROS 1 typestore
    typestore_ros1.register(
        get_types_from_msg(CUSTOM_POINT_MSG_ROS1, "livox_ros_driver2/CustomPoint")
    )

    # Register the CustomMsg type in ROS 1 typestore
    typestore_ros1.register(
        get_types_from_msg(CUSTOM_MSG_LIVOX_ROS1, "livox_ros_driver2/CustomMsg")
    )

    # Initialize the typestore for ROS 2
    typestore_ros2 = get_typestore(Stores.ROS2_HUMBLE)

    # Register the CustomPoint type in ROS 2 typestore
    typestore_ros2.register(
        get_types_from_msg(CUSTOM_POINT_MSG_ROS2, "livox_ros_driver2/msg/CustomPoint")
    )

    # Register the CustomMsg type in ROS 2 typestore
    typestore_ros2.register(
        get_types_from_msg(CUSTOM_MSG_LIVOX_ROS2, "livox_ros_driver2/msg/CustomMsg")
    )

    return typestore_ros1, typestore_ros2


def convert_bag(
    input_path,
    output_path,
    include_topics=None,
    exclude_topics=None,
    include_msgtypes=None,
    exclude_msgtypes=None,
):
    """
    Convert ROS2 bag to ROS1 bag format.

    Args:
        input_path: Path to the ROS2 bag directory or file
        output_path: Path where to save the ROS1 bag
        include_topics: List of topics to include (default: all)
        exclude_topics: List of topics to exclude (default: none)
        include_msgtypes: List of message types to include (default: all)
        exclude_msgtypes: List of message types to exclude (default: none)
    """
    # Set default values if not provided
    if include_topics is None:
        include_topics = []
    if exclude_topics is None:
        exclude_topics = []
    if include_msgtypes is None:
        include_msgtypes = []
    if exclude_msgtypes is None:
        exclude_msgtypes = []

    # Set up typestores with custom message definitions
    typestore_ros1, typestore_ros2 = setup_typestores()

    # Convert the bag
    convert(
        srcs=[Path(input_path)],  # Source ROS 2 bag files
        dst=Path(output_path),  # Destination ROS 1 bag path
        dst_storage="sqlite3",
        dst_version=2,  # Destination bag version (2 for ROS1)
        compress=None,  # No compression
        compress_mode="file",  # Default compress mode
        default_typestore=typestore_ros2,  # Typestore for the ROS 2 messages (source)
        typestore=typestore_ros1,  # Typestore for conversion to ROS 1 (destination)
        exclude_topics=exclude_topics,  # Topics to exclude
        include_topics=include_topics,  # Topics to include
        exclude_msgtypes=exclude_msgtypes,  # Message types to exclude
        include_msgtypes=include_msgtypes,  # Message types to include
    )

    print(f"Bag file successfully converted from: {input_path}")
    print(f"to: {output_path}")


def main():
    parser = argparse.ArgumentParser(description="Convert ROS2 bags to ROS1 format")
    parser.add_argument(
        "--input", "-i", required=True, help="Path to ROS2 bag directory or file"
    )
    parser.add_argument(
        "--output", "-o", required=True, help="Path for output ROS1 bag file"
    )
    parser.add_argument(
        "--topics",
        "-t",
        nargs="+",
        default=["/livox/lidar", "/livox/imu"],
        help="List of topics to include (default: /livox/lidar /livox/imu)",
    )
    parser.add_argument(
        "--exclude-topics",
        "-e",
        nargs="+",
        default=[],
        help="List of topics to exclude",
    )
    parser.add_argument(
        "--include-msgtypes",
        "-m",
        nargs="+",
        default=["sensor_msgs/msg/Image", "sensor_msgs/msg/CameraInfo"],
        help="List of message types to include",
    )
    parser.add_argument(
        "--exclude-msgtypes",
        "-x",
        nargs="+",
        default=[],
        help="List of message types to exclude",
    )

    args = parser.parse_args()

    try:
        convert_bag(
            args.input,
            args.output,
            include_topics=args.topics,
            exclude_topics=args.exclude_topics,
            include_msgtypes=args.include_msgtypes,
            exclude_msgtypes=args.exclude_msgtypes,
        )
    except Exception as e:
        print(f"Error converting bag: {e}", file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
