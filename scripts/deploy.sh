#!/usr/bin/env bash
# Build images, generate configs, deploy the lab and wait for convergence.
. "$(dirname "$0")/lib.sh"
cd "$ROOT"
command -v containerlab >/dev/null || die "containerlab not installed: bash -c \"\$(curl -sL https://get.containerlab.dev)\""
log "building images"
docker build -q -t resnet-frr:latest images/frr  >/dev/null || die "frr image build failed"
docker build -q -t resnet-host:latest images/host >/dev/null || die "host image build failed"
log "generating configs"
python3 tools/gen_configs.py
chmod 644 configs/*/frr.conf configs/daemons configs/vtysh.conf
chmod +x node-scripts/*.sh scripts/*.sh
mkdir -p results; echo frr > results/.vrrp_impl; echo default > results/.profile
log "deploying topology"
containerlab deploy -t resnet.clab.yml --reconfigure || die "deploy failed"
log "waiting for OSPF + VRRP (default timers: up to ~60s)"
wait_converged 180
"$ROOT/scripts/verify.sh"
