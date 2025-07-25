import os
import sys
import subprocess
import argparse
import tempfile
import logging
import re
import boto3
import requests
from botocore.exceptions import ClientError
from urllib.parse import urlparse

# Configure logging
logging.basicConfig(
    level=logging.INFO, format="%(asctime)s - %(name)s - %(levelname)s - %(message)s"
)
logger = logging.getLogger("bag_processor")


def get_s3_client():
    """Create and return an S3 client with custom endpoint if specified"""
    print("Creating S3 client")
    # Check for custom endpoint URL
    endpoint_url = os.environ.get("AWS_S3_ENDPOINT_URL")

    s3_config = boto3.session.Config(signature_version="s3v4")

    # Create S3 client with or without custom endpoint
    if endpoint_url:
        logger.info(f"Using custom S3 endpoint: {endpoint_url}")
        s3_client = boto3.client(
            "s3",
            endpoint_url=endpoint_url,
            region_name=os.environ.get("AWS_DEFAULT_REGION", "us-east-1"),
            config=s3_config,
        )
    else:
        s3_client = boto3.client("s3", config=s3_config)

    return s3_client


def is_s3_path(path):
    """Check if a path is an S3 path (s3://bucket/key)"""
    return path.startswith("s3://")


def parse_s3_path(s3_path):
    """Parse an S3 path into bucket and key"""
    print(f"Parsing S3 path: {s3_path}")
    parsed = urlparse(s3_path)
    if not parsed.netloc:
        raise ValueError(f"Invalid S3 path: {s3_path}")

    bucket = parsed.netloc
    # Remove leading slash from key
    key = parsed.path.lstrip("/")

    return bucket, key


def download_from_s3(s3_path, local_path):
    """Download a file or directory from S3 to local storage"""
    print(f"Downloading from S3: {s3_path}")
    bucket, key = parse_s3_path(s3_path)
    s3_client = get_s3_client()

    try:
        logger.info(f"Downloading from S3: {s3_path} to {local_path}")

        # Check if this is a directory (prefix) in S3
        if key.endswith("/") or not key:
            print(f"Downloading directory from S3: {s3_path}")
            # List objects with this prefix
            paginator = s3_client.get_paginator("list_objects_v2")
            result = paginator.paginate(Bucket=bucket, Prefix=key)

            # Create the local directory if it doesn't exist
            os.makedirs(local_path, exist_ok=True)

            download_count = 0
            # Download each object
            for page in result:
                if "Contents" in page:
                    for obj in page["Contents"]:
                        # Calculate relative path
                        rel_path = obj["Key"][len(key) :].lstrip("/")
                        if not rel_path:  # Skip the directory itself
                            continue

                        # Create local path
                        local_file_path = os.path.join(local_path, rel_path)

                        # Create directories if needed
                        os.makedirs(os.path.dirname(local_file_path), exist_ok=True)

                        # Download the file
                        print(f"Downloading file: {obj['Key']}")
                        s3_client.download_file(bucket, obj["Key"], local_file_path)
                        download_count += 1

            print(f"Downloaded {download_count} files from S3")
            return local_path
        else:
            # It's a single file, download it
            print(f"Downloading single file: {key}")
            os.makedirs(os.path.dirname(local_path), exist_ok=True)
            s3_client.download_file(bucket, key, local_path)
            print(f"Download complete: {local_path}")
            return local_path

    except ClientError as e:
        print(f"S3 download error: {e}")
        logger.error(f"Error downloading from S3: {e}")
        raise


def upload_to_s3(local_path, s3_path):
    """Upload a file to S3"""
    print(f"Uploading to S3: {local_path} -> {s3_path}")

    # Verify the local file exists
    if not os.path.exists(local_path):
        error_msg = f"File does not exist: {local_path}"
        print(error_msg)
        raise FileNotFoundError(error_msg)

    bucket, key = parse_s3_path(s3_path)
    s3_client = get_s3_client()

    try:
        logger.info(f"Uploading to S3: {local_path} to {s3_path}")
        s3_client.upload_file(local_path, bucket, key)
        print(f"Upload successful: {s3_path}")

        # Get the public URL if available
        if os.environ.get("AWS_S3_ENDPOINT_URL"):
            endpoint = os.environ.get("AWS_S3_ENDPOINT_URL")
            url = f"{endpoint}/{bucket}/{key}"
        else:
            region = os.environ.get("AWS_DEFAULT_REGION", "us-east-1")
            url = f"https://s3.{region}.amazonaws.com/{bucket}/{key}"

        logger.info(f"File uploaded successfully. URL: {url}")
        return s3_path
    except ClientError as e:
        print(f"S3 upload error: {e}")
        logger.error(f"Error uploading to S3: {e}")
        raise


def detect_bag_path(path):
    """
    Detect if the path is a ROS1 bag file or a ROS2 bag directory
    Returns the actual path to use
    """
    print(f"Examining path: {path}")

    if os.path.isdir(path):
        # Check if it's a ROS2 bag directory
        if os.path.isfile(os.path.join(path, "metadata.yaml")):
            print(f"Detected ROS2 bag directory with metadata.yaml")
            return path

        # Check for db3 or mcap files
        files = os.listdir(path)
        db3_files = [f for f in files if f.endswith(".db3")]
        mcap_files = [f for f in files if f.endswith(".mcap")]

        if db3_files:
            print(f"Detected ROS2 bag directory with db3 files")
            return path
        elif mcap_files:
            print(f"Detected ROS2 bag directory with mcap files")
            return path

    elif os.path.isfile(path):
        if path.endswith(".bag"):
            print(f"Detected ROS1 bag file")
            return path

    # Try to find a bag file in the given directory
    if os.path.isdir(path):
        bag_files = [f for f in os.listdir(path) if f.endswith(".bag")]
        if bag_files:
            bag_path = os.path.join(path, bag_files[0])
            print(f"Found bag file in directory: {bag_files[0]}")
            return bag_path

    # If we can't determine, just return the original path
    print(f"No specific bag format detected, using original path")
    return path


def downsample_point_cloud(input_path, output_path, voxel_size=0.05):
    """
    Downsample a point cloud file using voxel grid downsampling

    Args:
        input_path: Path to the input point cloud file (PCD or PLY)
        output_path: Path to save the downsampled point cloud file
        voxel_size: Size of the voxel for downsampling (default: 0.05)

    Returns:
        Path to the downsampled point cloud
    """
    print(f"Downsampling point cloud: {input_path} with voxel size {voxel_size}")

    # Verify input file exists
    if not os.path.exists(input_path):
        error_msg = f"Point cloud file does not exist: {input_path}"
        print(error_msg)
        raise FileNotFoundError(error_msg)

    # Create output directory if it doesn't exist
    os.makedirs(os.path.dirname(os.path.abspath(output_path)), exist_ok=True)

    logger.info(
        f"Downsampling point cloud: {input_path} -> {output_path} (voxel size: {voxel_size})"
    )

    try:
        # Use Open3D for downsampling
        import open3d as o3d

        # Read the point cloud file
        print(f"Reading point cloud file with Open3D")
        point_cloud = o3d.io.read_point_cloud(input_path)

        # Get original point count
        original_points = len(point_cloud.points)
        print(f"Original point cloud has {original_points} points")

        # Perform voxel grid downsampling
        print(f"Performing voxel grid downsampling with voxel size: {voxel_size}")
        downsampled_point_cloud = point_cloud.voxel_down_sample(
            voxel_size=float(voxel_size)
        )

        # Get downsampled point count
        downsampled_points = len(downsampled_point_cloud.points)
        print(f"Downsampled point cloud has {downsampled_points} points")
        print(f"Reduction ratio: {downsampled_points / original_points:.2%}")

        # Determine output format based on file extension
        _, ext = os.path.splitext(output_path)
        ext = ext.lower()

        # Write the downsampled point cloud
        print(f"Writing downsampled point cloud to {output_path}")
        if ext == ".pcd":
            o3d.io.write_point_cloud(
                output_path, downsampled_point_cloud, write_ascii=False
            )
        elif ext == ".ply":
            o3d.io.write_point_cloud(output_path, downsampled_point_cloud)
        else:
            # Default to PLY format if extension is unknown
            new_output_path = output_path + ".ply"
            o3d.io.write_point_cloud(new_output_path, downsampled_point_cloud)
            output_path = new_output_path

        print(f"Downsampled point cloud saved to {output_path}")
        logger.info(
            f"Successfully downsampled point cloud from {original_points} to {downsampled_points} points"
        )
        return output_path

    except Exception as e:
        print(f"Error downsampling point cloud: {e}")
        logger.error(f"Error downsampling point cloud: {e}")
        raise


def convert_pcd_to_ply(pcd_path, ply_path=None):
    """
    Convert a PCD file to PLY format using Open3D

    Args:
        pcd_path: Path to the input PCD file
        ply_path: Path to the output PLY file (default: same as PCD but with .ply extension)

    Returns:
        Path to the generated PLY file
    """
    print(f"Converting PCD to PLY: {pcd_path}")

    # Verify PCD file exists
    if not os.path.exists(pcd_path):
        error_msg = f"PCD file does not exist: {pcd_path}"
        print(error_msg)
        raise FileNotFoundError(error_msg)

    if ply_path is None:
        ply_path = os.path.splitext(pcd_path)[0] + ".ply"

    logger.info(f"Converting PCD to PLY: {pcd_path} -> {ply_path}")

    try:
        # Use Open3D for conversion
        import open3d as o3d

        # Read the PCD file
        print(f"Reading PCD file with Open3D")
        point_cloud = o3d.io.read_point_cloud(pcd_path)

        # Write to PLY
        print(f"Writing PLY file")
        o3d.io.write_point_cloud(ply_path, point_cloud)

        print(f"PLY file created: {ply_path}")
        logger.info(f"Successfully converted PCD to PLY with Open3D")
        return ply_path

    except Exception as e:
        print(f"Error converting PCD to PLY: {e}")
        logger.error(f"Error converting PCD to PLY: {e}")
        raise


def run_process_bag(bag_path, output_base):
    """
    Run process_bag.sh with an explicit output base (no extension),
    then return the .pcd path by construction.
    """
    process_script = "/root/process_bag.sh"
    cmd = [process_script, bag_path, output_base]

    logger.info(f"Running: {' '.join(cmd)}")
    # Stream the script's own output directly to the console
    subprocess.run(cmd, check=True, text=True)

    # We know process_bag.sh will emit <output_base>.pcd
    return f"{output_base}.pcd"


def notify_backend(scan_id, api_token, status="success"):
    """
    Notify the backend API that processing is complete

    Args:
        scan_id: The scan ID to update
        api_token: API token for authentication
        status: Processing status (success or error)

    Returns:
        True if notification was successful, False otherwise
    """
    if not scan_id or not api_token:
        logger.info("Skipping backend notification (no scan_id or api_token provided)")
        return False

    api_url = f"https://api.wbuilt.eu/api/scans/{scan_id}/"
    headers = {
        "Content-Type": "application/json",
        "Authorization": f"Bearer {api_token}",
    }
    data = {"processStatus": status}

    try:
        logger.info(f"Notifying backend API: scan_id={scan_id}, status={status}")
        print(f"Notifying backend API: {api_url}")

        response = requests.put(api_url, json=data, headers=headers)
        response.raise_for_status()

        logger.info(f"Backend API notification successful: {response.status_code}")
        print(f"Backend API notification successful: {response.status_code}")
        return True

    except requests.exceptions.RequestException as e:
        logger.error(f"Failed to notify backend API: {e}")
        print(f"Failed to notify backend API: {e}")
        return False


def main():
    parser = argparse.ArgumentParser(
        description="Process ROS bags (local or S3) with FAST-LIVO2"
    )
    parser.add_argument("input", help="Input bag path (local or S3 URL)")
    parser.add_argument("output", help="Output path for point cloud (local or S3 URL)")
    parser.add_argument(
        "--format",
        choices=["pcd", "ply", "both"],
        default="both",
        help="Output format: pcd, ply, or both (default: both)",
    )
    parser.add_argument("--debug", action="store_true", help="Enable debug logging")

    # Add new arguments for backend API notification
    parser.add_argument("--scan_id", help="Scan ID for backend API notification")
    parser.add_argument("--api_token", help="API token for backend authentication")

    # Add new arguments for point cloud downsampling
    parser.add_argument(
        "--downsample_point_cloud_path",
        help="Path to save the downsampled point cloud (S3 URL)",
    )
    parser.add_argument(
        "--downsample_voxel_size",
        default=0.05,
        type=float,
        help="Voxel size for downsampling (default: 0.05)",
    )

    args = parser.parse_args()

    print(
        f"Starting with input: {args.input}, output: {args.output}, format: {args.format}"
    )

    if args.scan_id and args.api_token:
        print(f"Backend API notification enabled: scan_id={args.scan_id}")
    else:
        print("Backend API notification disabled (missing scan_id or api_token)")

    if args.downsample_point_cloud_path:
        print(
            f"Point cloud downsampling enabled: output path={args.downsample_point_cloud_path}, voxel size={args.downsample_voxel_size}"
        )
    else:
        print(
            "Point cloud downsampling disabled (no downsample_point_cloud_path provided)"
        )

    if args.debug:
        logger.setLevel(logging.DEBUG)
        print(f"Debug logging enabled")

    input_path = args.input
    output_path = args.output
    output_format = args.format
    downsample_path = args.downsample_point_cloud_path
    downsample_voxel_size = args.downsample_voxel_size
    process_status = "success"

    try:
        print(f"Creating temporary working directory")
        with tempfile.TemporaryDirectory() as temp_dir:
            print(f"Temporary directory created")

            # Handle input path (download from S3 if needed)
            local_input_path = input_path
            if is_s3_path(input_path):
                local_input_path = os.path.join(temp_dir, "input_bag")
                download_from_s3(input_path, local_input_path)

            # Detect and use the actual bag path
            local_input_path = detect_bag_path(local_input_path)
            print(f"Using bag path: {local_input_path}")

            local_output_base = os.path.join(temp_dir, "output")

            # Process the bag
            result_pcd_path = run_process_bag(local_input_path, local_output_base)

            if not result_pcd_path:
                error_msg = "Failed to generate PCD file"
                print(error_msg)
                logger.error(error_msg)
                process_status = "error"
                if args.scan_id and args.api_token:
                    notify_backend(args.scan_id, args.api_token, process_status)
                sys.exit(1)

            print(f"Processing completed, PCD file: {result_pcd_path}")

            # Handle output format
            result_ply_path = None
            if output_format in ["ply", "both"]:
                # Convert PCD to PLY
                result_ply_path = convert_pcd_to_ply(result_pcd_path)
                print(f"PLY file created: {result_ply_path}")

            # Handle downsampling if requested
            if downsample_path:
                print(f"Downsampling point cloud to {downsample_path}")

                # Determine which file to downsample (PCD or PLY)
                # Prefer PLY if available
                source_file = result_ply_path if result_ply_path else result_pcd_path

                # Create a local path for the downsampled file in the temp directory
                _, ext = os.path.splitext(source_file)
                local_downsampled_path = os.path.join(temp_dir, f"downsampled{ext}")

                # Perform downsampling
                local_downsampled_path = downsample_point_cloud(
                    source_file, local_downsampled_path, downsample_voxel_size
                )

                # Upload the downsampled file to S3
                if is_s3_path(downsample_path):
                    print(f"Uploading downsampled point cloud to S3")
                    upload_to_s3(local_downsampled_path, downsample_path)
                else:
                    # Copy to local destination
                    print(f"Copying downsampled point cloud to {downsample_path}")
                    os.makedirs(
                        os.path.dirname(os.path.abspath(downsample_path)), exist_ok=True
                    )
                    subprocess.run(
                        ["cp", local_downsampled_path, downsample_path], check=True
                    )

            # Handle output path (upload to S3 if needed)
            if is_s3_path(output_path):
                # Check if this is a PLY-only request
                if output_format == "ply":
                    print(f"Uploading PLY to S3")
                    upload_to_s3(result_ply_path, output_path)
                else:
                    # For "both", upload both files
                    # Determine S3 paths for each file
                    s3_base, s3_ext = os.path.splitext(output_path)
                    s3_pcd_path = f"{s3_base}.pcd"
                    s3_ply_path = f"{s3_base}.ply"

                    print(f"Uploading PCD to S3")
                    upload_to_s3(result_pcd_path, s3_pcd_path)

                    print(f"Uploading PLY to S3")
                    upload_to_s3(result_ply_path, s3_ply_path)
            else:
                # Local destination
                if output_format == "ply":
                    # For PLY-only, copy the PLY file to the output location
                    local_ply_path = output_path
                    if not local_ply_path.endswith(".ply"):
                        local_ply_path = os.path.splitext(local_ply_path)[0] + ".ply"

                    print(f"Creating directory for PLY output")
                    os.makedirs(
                        os.path.dirname(os.path.abspath(local_ply_path)),
                        exist_ok=True,
                    )

                    print(f"Copying PLY file to: {local_ply_path}")
                    subprocess.run(["cp", result_ply_path, local_ply_path], check=True)
                    logger.info(f"Copied PLY file to {local_ply_path}")
                else:
                    # For "both", copy both files
                    local_base = os.path.splitext(output_path)[0]
                    local_pcd_path = f"{local_base}.pcd"
                    local_ply_path = f"{local_base}.ply"

                    print(f"Creating directory for output files")
                    os.makedirs(
                        os.path.dirname(os.path.abspath(local_pcd_path)),
                        exist_ok=True,
                    )

                    print(f"Copying PCD file to: {local_pcd_path}")
                    subprocess.run(["cp", result_pcd_path, local_pcd_path], check=True)

                    print(f"Copying PLY file to: {local_ply_path}")
                    subprocess.run(["cp", result_ply_path, local_ply_path], check=True)
                    logger.info(f"Copied PCD file to {local_pcd_path}")
                    logger.info(f"Copied PLY file to {local_ply_path}")

            print(f"Processing completed successfully")
            logger.info("Processing completed successfully")

            # Notify backend API if scan_id and api_token are provided
            if args.scan_id and args.api_token:
                notify_backend(args.scan_id, args.api_token, process_status)

    except Exception as e:
        print(f"Error: {e}")
        logger.error(f"Error processing bag: {e}")
        process_status = "error"

        # Notify backend of the error if scan_id and api_token are provided
        if args.scan_id and args.api_token:
            notify_backend(args.scan_id, args.api_token, process_status)

        sys.exit(1)


if __name__ == "__main__":
    print(f"Starting bag processing")
    main()
    print(f"Bag processing completed")
