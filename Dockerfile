FROM debian:bookworm-slim

RUN apt-get update && \
    apt-get install -y \
        git build-essential pkg-config cmake \
        libasound2-dev libopus-dev libavcodec-dev libavutil-dev \
        libavformat-dev libssl-dev socat dumb-init \
        python3 && \
    rm -rf /var/lib/apt/lists/*

WORKDIR /opt

RUN git clone --depth 1 https://github.com/baresip/re.git && \
    git clone --depth 1 https://github.com/baresip/rem.git && \
    git clone --depth 1 https://github.com/baresip/baresip.git

RUN cd re && \
    cmake -B build -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/usr/local && \
    cmake --build build -j$(nproc) && \
    cmake --install build && \
    ldconfig

RUN cd rem && \
    cmake -B build -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/usr/local && \
    cmake --build build -j$(nproc) && \
    cmake --install build && \
    ldconfig

RUN cd baresip && \
    cmake -B build \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX=/usr/local \
        -DSTATIC=OFF \
        -DUSE_OPUS=ON \
        -DUSE_G711=ON && \
    cmake --build build -j$(nproc) && \
    cmake --install build && \
    ldconfig

COPY entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod +x /usr/local/bin/entrypoint.sh

ENTRYPOINT ["dumb-init", "--", "/usr/local/bin/entrypoint.sh"]