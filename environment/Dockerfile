FROM scratch
ADD runtime/ubuntu-eda.tar.xz /
COPY --chmod=755 runtime/sta /usr/local/bin/sta
COPY runtime/OpenSTA-LICENSE /usr/local/share/licenses/OpenSTA-LICENSE
COPY runtime/CUDD-LICENSE /usr/local/share/licenses/CUDD-LICENSE
COPY kit/ /opt/sky130hd/
ENV PYTHONDONTWRITEBYTECODE=1
ENV PATH=/usr/local/bin:/usr/bin:/bin
WORKDIR /app
COPY starter/ /app/
COPY starter/rtl/ /opt/starter/rtl/
COPY starter/capture/ /opt/l3-record/
COPY lab_processes.py /opt/l3-lab/processes.py
RUN sha256sum -c /opt/sky130hd/SHA256SUMS && test "$(sta -version)" = "3.1.0"
CMD ["/bin/bash"]
