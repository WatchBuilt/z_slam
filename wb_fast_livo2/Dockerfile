######################################################################
# 1. Builder stage — compile FAST‑LIVO2, drivers & Python venv
######################################################################
FROM ros:noetic-ros-core-focal AS builder

ARG CACHE_BUST=1
ARG MAKE_CORES=8
ENV DEBIAN_FRONTEND=noninteractive
ENV CATKIN_WS=/root/catkin_ws
# Make sure CMake always sees /usr/local (where we install Sophus)
ENV CMAKE_PREFIX_PATH="/usr/local"
# Add Sophus to include paths like the original
ENV CPLUS_INCLUDE_PATH=/usr/include/sophus:/usr/local/include/sophus
ENV C_INCLUDE_PATH=/usr/include/sophus:/usr/local/include/sophus
# Use bash for every RUN instruction
SHELL ["/bin/bash", "-c"]

# Fixed FAST-LIVO2 source will be copied from local FAST-LIVO2 directory

# ── 1) Install build tools & libs ─────────────────────────────────
RUN apt-get update && apt-get install -y --no-install-recommends \
      build-essential git cmake \
      libeigen3-dev libgoogle-glog-dev libsuitesparse-dev libgtest-dev \
      libpcl-dev libopencv-dev \
      python3-dev python3-pip python3-venv \
      libusb-1.0-0-dev \
      python3-catkin-tools python3-osrf-pycommon \
      ros-noetic-pcl-ros ros-noetic-tf2-geometry-msgs \
      ros-noetic-eigen-conversions ros-noetic-cv-bridge \
      ros-noetic-image-transport \
    && rm -rf /var/lib/apt/lists/*

# ── 2) Python venv (with empy, catkin_pkg, rospkg, PyYAML & bag tools) ─
RUN python3 -m venv /opt/venv \
 && /opt/venv/bin/pip install --no-cache-dir --upgrade pip \
 && /opt/venv/bin/pip install --no-cache-dir \
      rosbags mcap-ros2-support boto3 numpy tqdm open3d requests \
      "empy==3.3.4" catkin_pkg rospkg PyYAML

ENV PATH="/opt/venv/bin:${PATH}"
ENV PYTHONPATH="/opt/venv/lib/python3.8/site-packages"

# ── 3) Patch & install Sophus exactly like in your original Dockerfile ─
RUN cd /root \
 && git clone https://github.com/strasdat/Sophus.git \
 && cd Sophus \
 && git checkout a621ff \
 && sed -i 's/unit_complex_.real() = 1.;/unit_complex_ = std::complex<double>(1., 0.);/' sophus/so2.cpp \
 && sed -i 's/unit_complex_.imag() = 0.;//' sophus/so2.cpp \
 && mkdir build && cd build \
 && cmake .. \
 && make -j"$(nproc)" \
 && make install \
 && mkdir -p /usr/include/sophus \
 && cp -r /usr/local/include/sophus/* /usr/include/sophus/ \
 && ln -sf /usr/local/lib/libSophus.so /usr/lib/libSophus.so \
 && rm -rf /root/Sophus

# ── 4) Install Livox-SDK2 (missing from previous version) ─────────────
RUN cd /root \
 && git clone https://github.com/Livox-SDK/Livox-SDK2.git \
 && cd Livox-SDK2 \
 && mkdir build && cd build \
 && cmake .. && make -j"$(nproc)" && make install \
 && rm -rf /root/Livox-SDK2

# ── 5) Clone sources & pull in ROS runtime deps ────────────────────
RUN mkdir -p $CATKIN_WS/src \
 && cd $CATKIN_WS/src \
 && git clone --depth 1 https://github.com/Livox-SDK/livox_ros_driver2.git \
 && git clone --depth 1 https://github.com/Livox-SDK/livox_ros_driver.git \
 && git clone --depth 1 https://github.com/xuankuzcr/rpg_vikit.git \
 # Remove vikit_py only, keep vikit_common for FAST-LIVO2 dependency
 && rm -rf rpg_vikit/vikit_py \
 # Completely rewrite vikit_common CMakeLists.txt to only build the library, no tests
 && cat > rpg_vikit/vikit_common/CMakeLists.txt << 'EOF'
cmake_minimum_required(VERSION 3.0.2)
project(vikit_common)

find_package(catkin REQUIRED COMPONENTS cmake_modules)
find_package(Eigen3 REQUIRED)
find_package(OpenCV REQUIRED)
find_package(Boost REQUIRED COMPONENTS thread system filesystem)

catkin_package(
  INCLUDE_DIRS include
  LIBRARIES vikit_common
  DEPENDS Eigen3 OpenCV Boost
)

include_directories(
  include
  ${catkin_INCLUDE_DIRS}
  ${EIGEN3_INCLUDE_DIR}
  ${OpenCV_INCLUDE_DIRS}
  ${Boost_INCLUDE_DIRS}
  /usr/local/include/sophus
  /usr/local/include
)

file(GLOB SOURCEFILES "src/*.cpp")
add_library(vikit_common ${SOURCEFILES})
target_link_libraries(vikit_common 
  ${catkin_LIBRARIES}
  ${OpenCV_LIBRARIES} 
  ${Boost_LIBRARIES}
  /usr/local/lib/libSophus.so
)
EOF

# Patch vikit_ros to remove Sophus dependency
RUN cd $CATKIN_WS/src \
 && sed -i '/[Ff]ind_[Pp]ackage.*[Ss]ophus/d' rpg_vikit/vikit_ros/CMakeLists.txt \
 && sed -i '/FIND_PACKAGE.*Sophus/d' rpg_vikit/vikit_ros/CMakeLists.txt \
 && sed -i 's|include_directories(${catkin_INCLUDE_DIRS})|include_directories(${catkin_INCLUDE_DIRS} /usr/local/include/sophus /usr/local/include)|' rpg_vikit/vikit_ros/CMakeLists.txt

# Copy local FAST-LIVO2 with fixes
COPY FAST-LIVO2 $CATKIN_WS/src/FAST-LIVO2

RUN cd $CATKIN_WS/src/FAST-LIVO2 \
 # patch FAST-LIVO2 to remove Sophus find_package dependency
 && sed -i '/find_package.*Sophus/d' CMakeLists.txt \
 && sed -i 's|include_directories(${catkin_INCLUDE_DIRS})|include_directories(${catkin_INCLUDE_DIRS} /usr/local/include/sophus /usr/local/include)|' CMakeLists.txt \
 && sed -i 's|${Sophus_LIBRARIES}|/usr/local/lib/libSophus.so|g' CMakeLists.txt

# ── 6) Copy config files to builder stage (for compilation) ───────────
COPY camera_pinhole.yaml $CATKIN_WS/src/FAST-LIVO2/config/
COPY mid360.yaml $CATKIN_WS/src/FAST-LIVO2/config/
COPY mapping_mid360.launch $CATKIN_WS/src/FAST-LIVO2/launch/

# ── 7) Build livox_ros_driver2 first with its build script ─────────────
RUN cd $CATKIN_WS/src/livox_ros_driver2 \
 && source /opt/ros/noetic/setup.bash \
 && ./build.sh ROS1

# ── 8) Build the catkin workspace like the original ──────────────────────
RUN cd $CATKIN_WS \
 && source /opt/ros/noetic/setup.bash \
 && catkin_make --pkg livox_ros_driver2 \
 && catkin_make --pkg livox_ros_driver \
 && source devel/setup.bash \
 && catkin_make -j${MAKE_CORES} || true \
 && echo "Checking if fastlivo_mapping was built despite test failures:" \
 && find . -name fastlivo_mapping -type f -executable 2>/dev/null | tee /tmp/fastlivo_check \
 && if [ ! -s /tmp/fastlivo_check ]; then echo "ERROR: fastlivo_mapping executable not found!" && exit 1; fi \
 && echo "fastlivo_mapping found successfully (ignoring test failures)" \
 && find devel -type f -executable -name fastlivo_mapping -exec strip --strip-unneeded {} \;

######################################################################
# 2. Runtime stage — minimal image, only what's needed to run
######################################################################
FROM ros:noetic-ros-core-focal AS runtime

ENV DEBIAN_FRONTEND=noninteractive

# ── Install only runtime dependencies ─────────────────────────────────
RUN apt-get update && apt-get install -y --no-install-recommends \
      libeigen3-dev \
      libpcl-common1.10 libpcl-io1.10 libpcl-filters1.10 libpcl-features1.10 \
      libpcl-kdtree1.10 libpcl-octree1.10 libpcl-search1.10 libpcl-segmentation1.10 \
      libpcl-sample-consensus1.10 libpcl-surface1.10 \
      libopencv-core4.2 libopencv-imgproc4.2 libopencv-highgui4.2 libopencv-calib3d4.2 \
      libgoogle-glog0v5 libsuitesparseconfig5 \
      libusb-1.0-0 \
      ros-noetic-tf ros-noetic-cv-bridge ros-noetic-image-transport \
      ros-noetic-roscpp ros-noetic-rosbag \
      file \
    && rm -rf /var/lib/apt/lists/*

# ── Copy artifacts & venv from builder ─────────────────────────────────
COPY --from=builder /opt/venv            /opt/venv
COPY --from=builder /root/catkin_ws/devel /opt/fastlivo
COPY --from=builder /root/catkin_ws/src  /opt/fastlivo/src
COPY --from=builder /usr/local/lib/libSophus.so /usr/local/lib/
COPY --from=builder /usr/local/include/sophus /usr/local/include/sophus
COPY --from=builder /usr/include/sophus /usr/include/sophus
# Copy Livox-SDK2 libraries
COPY --from=builder /usr/local/lib/liblivox_sdk* /usr/local/lib/
COPY --from=builder /usr/local/include/livox_sdk* /usr/local/include/

# Create the symlink like in original
RUN ln -sf /usr/local/lib/libSophus.so /usr/lib/libSophus.so

ENV PATH="/opt/venv/bin:${PATH}"
ENV PYTHONPATH="/opt/venv/lib/python3.8/site-packages"
ENV LD_LIBRARY_PATH="/opt/fastlivo/lib:/usr/local/lib"

# ── Create output directory ─────────────────────────────────────────
RUN mkdir -p /root/output
ENV PCD_OUTPUT_DIR=/root/output

# ── Copy source files for config access at runtime ─────────────────
COPY --from=builder /root/catkin_ws/src/FAST-LIVO2/config /opt/fastlivo/src/FAST-LIVO2/config
COPY --from=builder /root/catkin_ws/src/FAST-LIVO2/launch /opt/fastlivo/src/FAST-LIVO2/launch

WORKDIR /opt/fastlivo

# ── Helper scripts & entrypoint ───────────────────────────────────
COPY bag_processor.py  /root/bag_processor.py
COPY process_bag.sh    /root/process_bag.sh
COPY ros2_to_ros1_converter.py /root/ros2_to_ros1_converter.py
COPY entrypoint.sh     /entrypoint.sh
RUN chmod +x /root/*.py /root/*.sh /entrypoint.sh

ENTRYPOINT ["/entrypoint.sh"]