######################################################################
# 1.  Builder stage — compile FAST‑LIVO2, drivers & Python venv
######################################################################
FROM ros:noetic-ros-core-focal AS builder

ARG MAKE_CORES=8
ENV DEBIAN_FRONTEND=noninteractive
ENV CATKIN_WS=/root/catkin_ws
# Make sure CMake always sees /usr/local (for our custom Sophus)
ENV CMAKE_PREFIX_PATH="/usr/local:${CMAKE_PREFIX_PATH}"

# Use bash for every RUN instruction
SHELL ["/bin/bash", "-c"]

# ── 1) Build‑time packages ─────────────────────────────────────────
RUN apt-get update && apt-get install -y --no-install-recommends \
        build-essential git cmake \
        libeigen3-dev libgoogle-glog-dev libsuitesparse-dev libgtest-dev \
        libpcl-dev libopencv-dev \
        python3-dev python3-pip python3-venv \
    && rm -rf /var/lib/apt/lists/*

# ── 2) Python venv (catkin + empy + bag tools) ────────────────────
RUN python3 -m venv /opt/venv && \
    /opt/venv/bin/pip install --no-cache-dir --upgrade pip && \
    /opt/venv/bin/pip install --no-cache-dir \
        rosbags mcap-ros2-support boto3 numpy tqdm open3d requests \
        empy catkin_pkg rospkg PyYAML

ENV PATH="/opt/venv/bin:${PATH}"
ENV PYTHONPATH="/opt/venv/lib/python3.8/site-packages"

# ── 3) Patch & install Sophus (header‑only variant) ───────────────
RUN cd /root && \
    git clone https://github.com/strasdat/Sophus.git && \
    cd Sophus && \
    git checkout a621ff && \
    sed -i 's/unit_complex_.real() = 1.;/unit_complex_ = std::complex<double>(1., 0.);/' sophus/so2.cpp && \
    sed -i 's/unit_complex_.imag() = 0.;//' sophus/so2.cpp && \
    mkdir build && cd build && \
    cmake .. && \
    make -j"$(nproc)" && make install && \
    rm -rf /root/Sophus

# ── 4a) Clone sources & ROS run‑time deps ─────────────────────────
RUN mkdir -p $CATKIN_WS/src && cd $CATKIN_WS/src && \
    git clone https://github.com/Livox-SDK/livox_ros_driver2.git && \
    git clone https://github.com/xuankuzcr/rpg_vikit.git && \
    git clone https://github.com/hku-mars/FAST-LIVO2.git && \
    # 🔧  vikIt's CMake tries to find Sophus. Remove the line — the headers
    #     are already on the include path, and the original Dockerfile
    #     never provided a SophusConfig.cmake either.
    sed -i '/find_package.*Sophus/d' \
        rpg_vikit/vikit_common/CMakeLists.txt && \
    apt-get update && \
    apt-get install -y --no-install-recommends \
        ros-noetic-pcl-ros \
        ros-noetic-tf2-geometry-msgs \
        ros-noetic-eigen-conversions && \
    rm -rf /var/lib/apt/lists/*

# ── 4b) Build workspace (headers supplied via include path) ───────
RUN bash -lc 'source /opt/ros/noetic/setup.bash && \
     cd $CATKIN_WS && \
     CXXFLAGS="-I/usr/include/sophus -I/usr/local/include/sophus" \
     catkin_make -j${MAKE_CORES} && \
     strip --strip-unneeded $(find devel -type f -executable -name fastlivo_mapping)'

######################################################################
# 2.  Runtime stage — tiny image with only what we need
######################################################################
FROM ros:noetic-ros-core-focal AS runtime

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
        libeigen3-dev \
        libpcl-common1.10 libpcl-io1.10 \
        libopencv-core4.2 libopencv-imgproc4.2 \
        libgoogle-glog0v5 libsuitesparse-dev \
    && rm -rf /var/lib/apt/lists/*

# ── Copy artefacts ────────────────────────────────────────────────
COPY --from=builder /opt/venv             /opt/venv
COPY --from=builder /root/catkin_ws/devel /opt/fastlivo

ENV PATH="/opt/venv/bin:${PATH}"
ENV PYTHONPATH="/opt/venv/lib/python3.8/site-packages"
ENV LD_LIBRARY_PATH="/opt/fastlivo/lib"

WORKDIR /opt/fastlivo

# ── Helper scripts & entrypoint ───────────────────────────────────
COPY bag_processor.py /root/bag_processor.py
COPY process_bag.sh   /root/process_bag.sh
COPY entrypoint.sh    /entrypoint.sh
RUN chmod +x /root/*.sh /entrypoint.sh

ENTRYPOINT ["/entrypoint.sh"]
