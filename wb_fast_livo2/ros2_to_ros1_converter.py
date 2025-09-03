#!/usr/bin/env python3
"""
ROS2 to ROS1 Bag Converter for Livox LiDAR data.
This script converts ROS2 bag files (including mcap format) to ROS1 bag format.
"""

import os
import sys
import argparse
from pathlib import Path
from rosbags.rosbag1 import Writer as Writer1
from rosbags.rosbag2 import Reader as Reader2
from rosbags.interfaces import Connection, ConnectionExtRosbag1, ConnectionExtRosbag2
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
std_msgs/msg/Header header # ROS standard message header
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


def downgrade_connection(rconn):
    """Convert rosbag2 connection to rosbag1 connection."""
    return Connection(
        rconn.id,
        rconn.topic,
        rconn.msgtype,  # Keep the SAME message type name!
        '',
        '',
        -1,
        ConnectionExtRosbag1(None, False),  # Default latching to False
        None,
    )


def convert_bag(
    input_path,
    output_path,
    include_topics=None,
    exclude_topics=None,
    include_msgtypes=None,
    exclude_msgtypes=None,
):
    """
    Convert ROS2 bag to ROS1 bag format using the same approach as official rosbags-convert.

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

    print(f"Starting conversion using official rosbags approach: {input_path} -> {output_path}")
    
    # Use the EXACT same approach as official convert_2to1
    store = get_typestore(Stores.ROS2_FOXY)
    # Use same store as reader, but with ROS1 Header message definition.
    ros1_store = get_typestore(Stores.ROS2_FOXY)
    noetic_store = get_typestore(Stores.ROS1_NOETIC)
    ros1_store.FIELDDEFS.pop('std_msgs/msg/Header', None)
    ros1_store.register({'std_msgs/msg/Header': noetic_store.FIELDDEFS['std_msgs/msg/Header']})
    
    try:
        with Reader2(Path(input_path)) as reader, Writer1(Path(output_path)) as writer:
            # Debug: Check if reader extracted message definitions
            custom_connections = [conn for conn in reader.connections if 'livox' in conn.msgtype]
            if custom_connections:
                print(f"Found {len(custom_connections)} Livox connections:")
                for conn in custom_connections:
                    print(f"  {conn.topic}: {conn.msgtype}, msgdef length: {len(conn.msgdef) if conn.msgdef else 0}")
                    if conn.msgdef:
                        print(f"    First 100 chars of msgdef: {conn.msgdef[:100]}...")
            
            # CRITICAL: Register extracted message definitions into the typestore
            # This is what the official converter must be doing!
            # First pass: collect all message definitions
            all_types = {}
            for conn in reader.connections:
                if conn.msgdef and conn.msgtype not in store.FIELDDEFS:
                    try:
                        types = get_types_from_msg(conn.msgdef, conn.msgtype)
                        all_types.update(types)
                        print(f"Parsed {conn.msgtype} - found {len(types)} total types")
                    except Exception as e:
                        print(f"Failed to parse {conn.msgtype}: {e}")
            
            # Second pass: register all types at once (handles dependencies properly)
            if all_types:
                try:
                    store.register(all_types)
                    print(f"Registered {len(all_types)} types in reading store")
                    
                    # Register in writing store too, handling Header conflicts
                    try:
                        ros1_store.register(all_types)
                        print(f"Registered {len(all_types)} types in writing store")
                    except Exception as e2:
                        # Handle Header conflicts by registering types individually
                        for typename, typedef in all_types.items():
                            if typename not in ros1_store.FIELDDEFS:
                                try:
                                    ros1_store.register({typename: typedef})
                                except Exception as e3:
                                    print(f"Skipped {typename}: {e3}")
                        print("Registered types individually in writing store")
                        
                except Exception as e:
                    print(f"Failed to register all types: {e}")
            
            # Check what's in the FOXY typestore after registration
            print(f"FOXY store has {len(store.FIELDDEFS)} type definitions")
            livox_types = [k for k in store.FIELDDEFS.keys() if 'livox' in k.lower()]
            if livox_types:
                print(f"Livox types in store: {livox_types}")
            else:
                print("Still no Livox types in store")
            connmap = {}
            
            # Filter connections (same as official)
            connections = [
                x for x in reader.connections
                if x.topic not in exclude_topics and 
                   (not include_topics or x.topic in include_topics)
            ]
            
            if not connections:
                raise Exception("No connections left for conversion after filtering.")
            
            print(f"Converting {len(connections)} topics:")
            
            # Add connections (same as official)
            for rconn in connections:
                candidate = downgrade_connection(rconn)
                print(f"  {rconn.topic}: {rconn.msgtype}")
                
                # Check if connection already exists
                existing_conn = None
                for conn in writer.connections:
                    if (conn.topic == candidate.topic and 
                        conn.msgtype == candidate.msgtype):
                        existing_conn = conn
                        break
                
                if existing_conn:
                    connmap[rconn.id] = existing_conn
                else:
                    try:
                        # Add connection using the same typestore as official converter
                        conn = writer.add_connection(
                            candidate.topic,
                            candidate.msgtype,
                            typestore=ros1_store,
                        )
                        connmap[rconn.id] = conn
                    except Exception as e:
                        print(f"Warning: Failed to add connection for {rconn.topic}: {e}")
                        continue
            
            if not connmap:
                raise Exception("No valid connections could be established.")
            
            # Count messages for progress
            message_count = 0
            error_count = 0
            
            print(f"Processing messages...")
            
            # Convert and write messages (same as official)
            for rconn, timestamp, data in reader.messages(connections=connections):
                if rconn.id not in connmap:
                    continue
                    
                try:
                    # Use the SAME conversion approach as official converter
                    ros1data = store.cdr_to_ros1(data, rconn.msgtype)
                    writer.write(connmap[rconn.id], timestamp, ros1data)
                    message_count += 1
                    
                    if message_count % 1000 == 0:
                        print(f"  Converted {message_count} messages...")
                        
                except Exception as e:
                    error_count += 1
                    if error_count <= 10:
                        print(f"Warning: Failed to convert message on topic {rconn.topic}: {e}")
                    elif error_count == 11:
                        print("  ... suppressing further conversion errors")
                    continue
            
            print(f"Conversion completed: {message_count} messages converted, {error_count} errors")
            
    except Exception as e:
        print(f"Error during bag conversion: {e}")
        if Path(output_path).exists():
            Path(output_path).unlink()
        raise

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
        default=["/livox/lidar", "/livox/imu", "/livox_lidar_publisher/camera_info", "/livox_lidar_publisher/image_raw"],
        help="List of topics to include (default: all livox topics)",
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
