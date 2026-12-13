# VNC performance test server for the Monitor (PR A). Built and run by
# serve.sh in this directory; see README.md.
#
# One X server that is also the VNC server (TigerVNC's Xtigervnc) and one X
# client: workload.py, or keyrecorder.py when serve.sh starts the `keys`
# role. No window manager, no password, no SSH, no other daemon. serve.sh
# publishes the RFB port (and the key recorder's control port) on the Mac's
# loopback only.
FROM ubuntu:24.04

# tigervnc-standalone-server  Xtigervnc (it brings the X library and
#                             setxkbmap, which are all the key recorder needs)
# python3-tk                  the workload's toolkit
# fonts-dejavu-core           the page text and the frame marker
# iproute2                    tc, only used by `serve.sh start --netem`
RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      tigervnc-standalone-server python3-tk fonts-dejavu-core iproute2 \
 && rm -rf /var/lib/apt/lists/* \
 && install -d -m 1777 /tmp/.X11-unix

COPY entrypoint.sh workload.py keyrecorder.py /opt/vnc-perf/

# The stock unprivileged account of the Ubuntu image. `--netem` is applied
# from outside with `docker exec -u 0`, so nothing in here runs as root.
USER ubuntu
WORKDIR /home/ubuntu
ENV HOME=/home/ubuntu
EXPOSE 5900
ENTRYPOINT ["/bin/bash", "/opt/vnc-perf/entrypoint.sh"]
