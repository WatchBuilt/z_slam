# FAST-LIVO2 Docker Container

This repository contains a Docker container that runs FAST-LIVO2 SLAM on ROS bag files to generate point cloud maps. The container is designed to be easy to use and flexible, supporting both local and S3 paths for input and output.

## Features

- **Automated Processing**: Simply provide an input bag and output path to process data
- **ROS1 & ROS2 Support**: Automatically detects and processes both ROS1 and ROS2 bag formats
- **S3 Integration**: Download bags from S3 and upload results back to S3
- **Multiple Output Formats**: Generate point clouds in both PCD and PLY formats
- **Containerized**: All dependencies are included in the container

## Quick Start

### Build the Container

```bash
./build.sh
```

### Basic Usage

Process a local bag file:

```bash
docker run -v /path/to/bags:/data wb-fast-livo2:latest /data/mybag.bag /data/output.pcd
```

### Output Formats

By default, the container generates both PCD and PLY files. You can specify the format:

```bash
# Generate only PCD
docker run -v /path/to/bags:/data wb-fast-livo2:latest /data/mybag.bag /data/output.pcd --format pcd

# Generate only PLY
docker run -v /path/to/bags:/data wb-fast-livo2:latest /data/mybag.bag /data/output.ply --format ply

# Generate both (default)
docker run -v /path/to/bags:/data wb-fast-livo2:latest /data/mybag.bag /data/output.pcd --format both
```

## Working with S3

### Prerequisites

Set up AWS credentials:

1. **Mount your AWS credentials**:

   ```bash
   docker run -v ~/.aws:/root/.aws wb-fast-livo2:latest s3://bucket/mybag.bag s3://bucket/output.pcd
   ```

2. **Or use environment variables**:
   ```bash
   docker run -e AWS_ACCESS_KEY_ID=your_key -e AWS_SECRET_ACCESS_KEY=your_secret wb-fast-livo2:latest s3://bucket/mybag.bag s3://bucket/output.pcd
   ```

### S3 Usage Examples

1. **Download from S3, save locally**:

   ```bash
   docker run -v /tmp:/output -v ~/.aws:/root/.aws wb-fast-livo2:latest s3://bucket/mybag.bag /output/result.pcd
   ```

2. **Process local file, upload to S3**:

   ```bash
   docker run -v /path/to/bags:/data -v ~/.aws:/root/.aws wb-fast-livo2:latest /data/mybag.bag s3://bucket/output.pcd
   ```

3. **Download from S3, process, upload back to S3**:
   ```bash
   docker run -v ~/.aws:/root/.aws wb-fast-livo2:latest s3://bucket/mybag.bag s3://bucket/output.pcd
   ```

## Input Bag Requirements

The container supports:

- **ROS1 bags**: Standard `.bag` files
- **ROS2 bags**: Directories containing `.mcap` or `.db3` files and metadata

Required topics:

- Livox LiDAR data: `/livox/lidar`
- IMU data: `/livox/imu`

## Output Files

By default, the container generates:

1. **PCD file**: Standard point cloud format from PCL library
2. **PLY file**: Polygon file format, compatible with most 3D visualization software

## Advanced Usage

### GUI Support (for RViz)

Run with X11 forwarding for visualization:

```bash
xhost +local:docker
docker run -it --rm --privileged \
  -e DISPLAY=$DISPLAY \
  -v /tmp/.X11-unix:/tmp/.X11-unix \
  -v /path/to/your/bagfiles:/data \
  wb-fast-livo2:latest
```

### Interactive Mode

Start an interactive shell:

```bash
docker run -it --rm --privileged -v /path/to/bags:/data wb-fast-livo2:latest bash
```

Then inside the container:

```bash
# Process local bag
/root/process_bag.sh /data/mybag.bag

# Process with Python wrapper
python /root/bag_processor.py /data/mybag.bag /data/output.pcd --format both
```

## Customization

### Configuration Files

The container includes default configurations for the Mid-360 LiDAR. If you need to customize:

1. Mount your custom config files:

   ```bash
   docker run -v /path/to/configs:/custom_configs \
     -v /path/to/bags:/data \
     wb-fast-livo2:latest
   ```

2. Inside the container, copy your configs:
   ```bash
   cp /custom_configs/your_config.yaml /root/catkin_ws/src/FAST-LIVO2/config/
   ```

## Troubleshooting

### Common Issues

1. **Unable to process ROS2 bag**:

   - Check that the bag contains the required topics
   - Ensure the bag format is supported (mcap or db3)

2. **S3 access denied**:

   - Verify your AWS credentials are correctly mounted or provided
   - Check that you have permission to access the specified S3 buckets

3. **Conversion error**:
   - Make sure the PCD file was correctly generated
   - Try running with the `--debug` flag to see detailed logs

## Technical Details

### Container Components

- **ROS Noetic**: Base ROS distribution
- **FAST-LIVO2**: Main SLAM algorithm
- **Python 3.12.3**: Used for S3 integration and bag conversion
- **PCL Tools**: For point cloud processing and format conversion
- **Livox SDK**: For LiDAR data handling

### Internal Architecture

1. The entrypoint script detects the command format and parameters
2. For S3 paths, it uses the Python wrapper to handle downloads/uploads
3. The process_bag.sh script handles the actual SLAM processing
4. Results are converted to the requested format(s) and saved/uploaded
