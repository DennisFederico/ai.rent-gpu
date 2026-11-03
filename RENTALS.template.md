# Rentals

Every conversation that rents a box records it here, so any later conversation can find it, change it or destroy it.
Lives in `~/.rent-gpu/RENTALS.md` (outside any repo, never committed); per-box SSH known_hosts files go in
`~/.rent-gpu/known_hosts/<provider>-<instance id>`. This file is the template it starts from.

## Active

(none)

<!-- Template, while a box is running:
- Provider / id: Vast 12345678 (offer 23456789), label qwen-box
- Card, location: RTX PRO 5000 48 GB, Spain
- Price: $0.71/h all-in (GPU $0.66 + disk $0.05; downloads $0.004/GB)
- Started: 2026-11-02 09:15 UTC
- Models: QWEN38='Q8' QWEN36='Q8' -> qwen38-q8-256k, qwen36-q8-256k, qwen38-q8-512k-q4kv
- SSH: root@1.2.3.4 -p 41234, key ~/.ssh/vast-ia, known_hosts ~/.rent-gpu/known_hosts/vast-12345678 (SHA256:...)
- Tunnel (PowerShell): ssh -N -L 127.0.0.1:19091:127.0.0.1:9090 -i $HOME\.ssh\vast-ia `
    -o UserKnownHostsFile=$HOME\.rent-gpu\known_hosts\vast-12345678 `
    -o StrictHostKeyChecking=yes -o ServerAliveInterval=30 -p 41234 root@1.2.3.4
- Kilo: http://127.0.0.1:19091/v1; qwen38-q8-256k / qwen36-q8-256k context 262144, qwen38-q8-512k-q4kv 524288
- Changes: (time, what)
-->

## History

| Start (UTC) | Provider / id | Card, location | Model | Hours | Cost | Notes |
|---|---|---|---|---:|---:|---|
