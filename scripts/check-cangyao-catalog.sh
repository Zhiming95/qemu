#!/usr/bin/env bash
set -euo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
repo_root=$(cd "$script_dir/.." && pwd)
QEMU_BIN="${1:-$repo_root/build/qemu-system-riscv64}"
CATALOG="${2:-$script_dir/cangyao-model-catalog.tsv}"

if [[ ! -x "$QEMU_BIN" ]]; then
    printf 'error: QEMU binary is not executable: %s\n' "$QEMU_BIN" >&2
    exit 1
fi
if [[ ! -f "$CATALOG" ]]; then
    printf 'error: catalog does not exist: %s\n' "$CATALOG" >&2
    exit 1
fi

help_names=$(mktemp)
catalog_names=$(mktemp)
cleanup_catalog_names() {
    unlink "$help_names"
    unlink "$catalog_names"
}
trap cleanup_catalog_names EXIT

"$QEMU_BIN" -device help | awk '
    /^name / {
        name = $0
        sub(/^name "/, "", name)
        sub(/".*$/, "", name)
        print name
    }
' | LC_ALL=C sort -u > "$help_names"

awk -F '\t' '
BEGIN {
    expected_header = "device_name\tstatus\tsource_or_qom\ttransport\tparent_graph\tmmio_or_bar\tirq_or_msi\tbackend_or_prerequisite\trequired_properties\tevidence\trationale"
    internal["machine-internal:aclint-swi"] = 1
    internal["machine-internal:aclint-mtimer"] = 1
    internal["machine-internal:aplic"] = 1
    internal["machine-internal:imsic"] = 1
    internal["machine-internal:dwc2-hosts"] = 1
    internal["machine-internal:mgmt-rv32-cluster"] = 1
    internal["machine-internal:mgmt-shared-sram"] = 1
    internal["machine-internal:mgmt-mailbox"] = 1
    wired_source["machine-internal:aclint-swi"] = "hw/intc/riscv_aclint.c:riscv.aclint.swi"
    wired_source["machine-internal:aclint-mtimer"] = "hw/intc/riscv_aclint.c:riscv.aclint.mtimer"
    wired_source["machine-internal:aplic"] = "hw/intc/riscv_aplic.c:riscv.aplic"
    wired_source["machine-internal:imsic"] = "hw/intc/riscv_imsic.c:riscv.imsic"
    wired_source["machine-internal:dwc2-hosts"] = "hw/usb/hcd-dwc2.c:dwc2-usb"
    wired_source["machine-internal:mgmt-rv32-cluster"] = "hw/riscv/cangyao_mgmt.c:cangyao_mgmt_realize"
    wired_source["machine-internal:mgmt-shared-sram"] = "hw/riscv/cangyao_mgmt.c:cangyao_mgmt_instance_init"
    wired_source["machine-internal:mgmt-mailbox"] = "hw/riscv/cangyao_mgmt.c:cangyao_mgmt_mailbox_ops"
    wired_source["sd-card"] = "hw/riscv/cangyao_rv64.c:cangyao_rv64_soc_realize (TYPE_SD_CARD)"
    wired_source["qemu-xhci"] = "hw/riscv/cangyao_rv64.c:cangyao_rv64_soc_realize (pci_create_simple, devfn=-1)"
    wired_source["pcie-root-port"] = "hw/riscv/cangyao_rv64.c:cangyao_rv64_soc_realize (qdev_new)"
    wired_source["pca9552"] = "hw/riscv/cangyao_rv64.c:cangyao_rv64_soc_realize (i2c_slave_create_simple)"
    wired_source["virtio-crypto-device"] = "hw/riscv/cangyao_rv64.c:cangyao_rv64_create_virtio_crypto (virtio-backend child)"
    wired_source["virtio-crypto-pci"] = "hw/riscv/cangyao_rv64.c:cangyao_rv64_create_virtio_crypto+cangyao_rv64_soc_realize (pci_new)"
    wired_source["virtio-gpu-device"] = "hw/riscv/cangyao_rv64.c:cangyao_rv64_soc_realize (virtio-gpu-pci child)"
    wired_source["virtio-gpu-pci"] = "hw/riscv/cangyao_rv64.c:cangyao_rv64_soc_realize (qdev_new, max_outputs=7)"
    wired_source["virtio-sound-device"] = "hw/riscv/cangyao_rv64.c:cangyao_rv64_soc_realize (virtio-sound-pci child)"
    wired_source["virtio-sound-pci"] = "hw/riscv/cangyao_rv64.c:cangyao_rv64_soc_realize (pci_create_simple)"
    wired_source["at24c-eeprom"] = "hw/riscv/cangyao_rv64.c:cangyao_rv64_soc_realize (at24c_eeprom_init)"
    wired_source["tmp105"] = "hw/riscv/cangyao_rv64.c:cangyao_rv64_attach_pvt (i2c_slave_create_simple)"
    wired_source["w25q64"] = "hw/riscv/cangyao_rv64.c:cangyao_rv64_soc_realize (ssi_create_peripheral)"
    wired_source["nvme"] = "hw/riscv/cangyao_rv64.c:cangyao_rv64_soc_realize (qdev_new, fixed BDF 0d.0)"
    wired_source["virtio-serial-device"] = "hw/riscv/cangyao_rv64.c:cangyao_rv64_soc_realize (virtio-serial-pci child)"
    wired_source["virtio-serial-pci"] = "hw/riscv/cangyao_rv64.c:cangyao_rv64_soc_realize (qdev_new, fixed BDF 0e.0)"
    wired_source["virtio-rng-device"] = "hw/riscv/cangyao_rv64.c:cangyao_rv64_soc_realize (virtio-rng-pci child)"
    wired_source["virtio-rng-pci"] = "hw/riscv/cangyao_rv64.c:cangyao_rv64_soc_realize (qdev_new, fixed BDF 08.0)"
    wired_source["virtio-tablet-device"] = "hw/riscv/cangyao_rv64.c:cangyao_rv64_soc_realize (virtio-tablet-pci child)"
    wired_source["virtio-tablet-pci"] = "hw/riscv/cangyao_rv64.c:cangyao_rv64_soc_realize (qdev_new, fixed BDF 15.0)"
    wired_source["ctucan_pci"] = "hw/riscv/cangyao_rv64.c:cangyao_rv64_create_ctucan+cangyao_rv64_soc_realize (pci_new, fixed BDF 0f.0)"
    wired_source["ufs"] = "hw/riscv/cangyao_rv64.c:cangyao_rv64_soc_realize (qdev_new, fixed BDF 03.0)"
    wired_source["riscv-iommu-pci"] = "hw/riscv/cangyao_rv64.c:cangyao_rv64_soc_realize (qdev_new, fixed BDF 16.0)"
    wired_evidence["machine-internal:aclint-swi"] = "machine-construction:aclint-swi:/riscv64/machine/cangyao-rv64/msip_mtip"
    wired_evidence["machine-internal:aclint-mtimer"] = "machine-construction:aclint-mtimer:/riscv64/machine/cangyao-rv64/msip_mtip"
    wired_evidence["machine-internal:aplic"] = "machine-construction:aplic:/riscv64/machine/cangyao-rv64/mmio_readable"
    wired_evidence["machine-internal:imsic"] = "machine-construction:imsic:/riscv64/machine/cangyao-rv64/mmio_readable"
    wired_evidence["machine-internal:dwc2-hosts"] = "machine-construction:dwc2-hosts:/riscv64/machine/cangyao-rv64/p2_dwc2_instances"
    wired_evidence["machine-internal:mgmt-rv32-cluster"] = "machine-construction:mgmt-rv32-cluster:/riscv64/machine/cangyao-rv64/p5_management_npu_failure_recovery"
    wired_evidence["machine-internal:mgmt-shared-sram"] = "machine-construction:mgmt-shared-sram:/riscv64/machine/cangyao-rv64/p5_management_topology_sram"
    wired_evidence["machine-internal:mgmt-mailbox"] = "machine-construction:mgmt-mailbox:/riscv64/machine/cangyao-rv64/p5_management_ddr_mailbox"
    wired_evidence["sd-card"] = "machine-construction:sd-card:hw/riscv/cangyao_rv64.c:cangyao_rv64_soc_realize:/riscv64/machine/cangyao-rv64/p2_sdhci_data_irq"
    wired_evidence["qemu-xhci"] = "machine-construction:qemu-xhci:hw/riscv/cangyao_rv64.c:cangyao_rv64_soc_realize:/riscv64/machine/cangyao-rv64/p2_usb_xhci"
    wired_evidence["pcie-root-port"] = "machine-construction:pcie-root-port:hw/riscv/cangyao_rv64.c:cangyao_rv64_soc_realize:/riscv64/machine/cangyao-rv64/p3_pcie_root_port_hotplug_bus"
    wired_evidence["pca9552"] = "machine-construction:pca9552:hw/riscv/cangyao_rv64.c:cangyao_rv64_soc_realize:/riscv64/machine/cangyao-rv64/p2_rk3588_count_parity"
    wired_evidence["virtio-crypto-device"] = "machine-construction:virtio-crypto-device:hw/riscv/cangyao_rv64.c:cangyao_rv64_create_virtio_crypto:/riscv64/machine/cangyao-rv64/p2_virtio_crypto"
    wired_evidence["virtio-crypto-pci"] = "machine-construction:virtio-crypto-pci:hw/riscv/cangyao_rv64.c:cangyao_rv64_create_virtio_crypto+cangyao_rv64_soc_realize:/riscv64/machine/cangyao-rv64/p2_virtio_crypto"
    wired_evidence["virtio-gpu-device"] = "machine-construction:virtio-gpu-device:hw/riscv/cangyao_rv64.c:cangyao_rv64_soc_realize:/riscv64/machine/cangyao-rv64/p2_rk3588_count_parity"
    wired_evidence["virtio-gpu-pci"] = "machine-construction:virtio-gpu-pci:hw/riscv/cangyao_rv64.c:cangyao_rv64_soc_realize:/riscv64/machine/cangyao-rv64/p2_rk3588_count_parity"
    wired_evidence["virtio-sound-device"] = "machine-construction:virtio-sound-device:hw/riscv/cangyao_rv64.c:cangyao_rv64_soc_realize:/riscv64/machine/cangyao-rv64/p2_rk3588_count_parity"
    wired_evidence["virtio-sound-pci"] = "machine-construction:virtio-sound-pci:hw/riscv/cangyao_rv64.c:cangyao_rv64_soc_realize:/riscv64/machine/cangyao-rv64/p2_rk3588_count_parity"
    wired_evidence["at24c-eeprom"] = "machine-construction:at24c-eeprom:hw/riscv/cangyao_rv64.c:cangyao_rv64_soc_realize:/riscv64/machine/cangyao-rv64/p2_rk3588_count_parity"
    wired_evidence["tmp105"] = "machine-construction:tmp105:hw/riscv/cangyao_rv64.c:cangyao_rv64_attach_pvt:/riscv64/machine/cangyao-rv64/p2_rk3588_count_parity"
    wired_evidence["w25q64"] = "machine-construction:w25q64:hw/riscv/cangyao_rv64.c:cangyao_rv64_soc_realize:/riscv64/machine/cangyao-rv64/p2_rk3588_count_parity"
    wired_evidence["nvme"] = "machine-construction:nvme:hw/riscv/cangyao_rv64.c:cangyao_rv64_soc_realize:/riscv64/machine/cangyao-rv64/p2_rk3588_count_parity"
    wired_evidence["virtio-serial-device"] = "machine-construction:virtio-serial-device:hw/riscv/cangyao_rv64.c:cangyao_rv64_soc_realize:/riscv64/machine/cangyao-rv64/p2_rk3588_count_parity"
    wired_evidence["virtio-serial-pci"] = "machine-construction:virtio-serial-pci:hw/riscv/cangyao_rv64.c:cangyao_rv64_soc_realize:/riscv64/machine/cangyao-rv64/p2_rk3588_count_parity"
    wired_evidence["virtio-rng-device"] = "machine-construction:virtio-rng-device:hw/riscv/cangyao_rv64.c:cangyao_rv64_soc_realize:/riscv64/machine/cangyao-rv64/p2_rk3588_count_parity"
    wired_evidence["virtio-rng-pci"] = "machine-construction:virtio-rng-pci:hw/riscv/cangyao_rv64.c:cangyao_rv64_soc_realize:/riscv64/machine/cangyao-rv64/p2_rk3588_count_parity"
    wired_evidence["virtio-tablet-device"] = "machine-construction:virtio-tablet-device:hw/riscv/cangyao_rv64.c:cangyao_rv64_soc_realize:/riscv64/machine/cangyao-rv64/p2_rk3588_count_parity"
    wired_evidence["virtio-tablet-pci"] = "machine-construction:virtio-tablet-pci:hw/riscv/cangyao_rv64.c:cangyao_rv64_soc_realize:/riscv64/machine/cangyao-rv64/p2_rk3588_count_parity"
    wired_evidence["ctucan_pci"] = "machine-construction:ctucan_pci:hw/riscv/cangyao_rv64.c:cangyao_rv64_create_ctucan+cangyao_rv64_soc_realize:/riscv64/machine/cangyao-rv64/p2_rk3588_count_parity"
    wired_evidence["ufs"] = "machine-construction:ufs:hw/riscv/cangyao_rv64.c:cangyao_rv64_soc_realize:/riscv64/machine/cangyao-rv64/p2_rk3588_count_parity"
    wired_evidence["riscv-iommu-pci"] = "machine-construction:riscv-iommu-pci:hw/riscv/cangyao_rv64.c:cangyao_rv64_soc_realize:/riscv64/machine/cangyao-rv64/p2_rk3588_count_parity"
}
NR == 1 {
    if ($0 != "# cangyao-model-catalog-v1") {
        printf "error: expected catalog schema marker cangyao-model-catalog-v1\n" > "/dev/stderr"
        failed = 1
    }
    next
}
NR == 2 {
    if ($0 != expected_header) {
        printf "error: catalog header does not match the v1 schema\n" > "/dev/stderr"
        failed = 1
    }
    next
}
{
    if (NF != 11) {
        printf "error: %s:%d has %d fields, expected 11\n", FILENAME, NR, NF > "/dev/stderr"
        failed = 1
        next
    }
    name = $1
    if (name == "" || name ~ /[[:space:]]/) {
        printf "error: %s:%d has an invalid device name\n", FILENAME, NR > "/dev/stderr"
        failed = 1
    }
    if ($2 !~ /^(machine_wired|runtime_optional|external_dependency|not_applicable)$/) {
        printf "error: %s:%d has invalid status %s for %s\n", FILENAME, NR, $2, name > "/dev/stderr"
        failed = 1
    }
    if ($2 == "machine_wired" &&
        (!(name in wired_evidence) || $3 != wired_source[name] ||
         $10 != wired_evidence[name])) {
        printf "error: machine_wired record %s lacks allowlisted machine-construction evidence\n", name > "/dev/stderr"
        failed = 1
    }
    if ($2 == "runtime_optional" &&
        ($4 == "runtime attachment" || $5 == "model-selected parent")) {
        printf "error: runtime_optional record %s lacks a concrete Cangyao attachment graph\n", name > "/dev/stderr"
        failed = 1
    }
    if ($2 == "external_dependency") {
        if ($8 !~ /^prerequisite:[^;]+; probe:[^;]+$/) {
            printf "error: external_dependency record %s lacks prerequisite and non-mutating probe\n", name > "/dev/stderr"
            failed = 1
        }
        if ($10 !~ ("^external_dependency:" name ":[^:]+:probe:")) {
            printf "error: external_dependency record %s lacks exact external probe evidence\n", name > "/dev/stderr"
            failed = 1
        }
    }
    if ($2 == "not_applicable") {
        if ($10 !~ ("^not_applicable:" name ":") ||
            $11 !~ /^architecture\/topology:/) {
            printf "error: not_applicable record %s lacks an architecture/topology reason\n", name > "/dev/stderr"
            failed = 1
        }
    }
    if ($11 ~ /(unavailable|not available)/) {
        printf "error: catalog rationale for %s makes an unsupported QEMU availability claim\n", name > "/dev/stderr"
        failed = 1
    }
    if ((name == "160s33b" || name == "25csm04" ||
         name == "320s33b" || name == "640s33b") &&
        $2 == "not_applicable") {
        printf "error: SSI flash model %s cannot be excluded as unavailable\n", name > "/dev/stderr"
        failed = 1
    }
    for (field = 3; field <= 10; field++) {
        if ($field == "") {
            printf "error: %s:%d has an empty required field %d for %s\n", FILENAME, NR, field, name > "/dev/stderr"
            failed = 1
        }
    }
    if ($11 == "" || $11 == "-") {
        printf "error: %s:%d has an empty rationale for %s\n", FILENAME, NR, name > "/dev/stderr"
        failed = 1
    }
    if (++seen[name] != 1) {
        printf "error: duplicate catalog record for %s\n", name > "/dev/stderr"
        failed = 1
    }
    if (name in internal) {
        internal_seen[name]++
        if ($2 != "machine_wired") {
            printf "error: machine-internal record %s must be machine_wired\n", name > "/dev/stderr"
            failed = 1
        }
    } else if (name ~ /^machine-internal:/) {
        printf "error: unknown machine-internal catalog record %s\n", name > "/dev/stderr"
        failed = 1
    } else {
        print name
    }
    count[$2]++
}
END {
    for (name in internal) {
        if (internal_seen[name] != 1) {
            printf "error: required machine-internal record missing: %s\n", name > "/dev/stderr"
            failed = 1
        }
    }
    if (failed) {
        exit 1
    }
    for (status in count) {
        printf "status\t%s\t%d\n", status, count[status] > "/dev/stderr"
    }
}
' "$CATALOG" | LC_ALL=C sort -u > "$catalog_names"

if ! cmp -s "$help_names" "$catalog_names"; then
    printf 'error: catalog device names do not exactly match %s -device help\n' "$QEMU_BIN" >&2
    printf 'missing catalog records:\n' >&2
    comm -23 "$help_names" "$catalog_names" >&2
    printf 'catalog-only non-internal records:\n' >&2
    comm -13 "$help_names" "$catalog_names" >&2
    exit 1
fi

help_count=$(wc -l < "$help_names")
catalog_count=$(awk 'NR > 2 { count++ } END { print count + 0 }' "$CATALOG")
if (( catalog_count != help_count + 8 )); then
    printf 'error: catalog has %d records; expected %d help models plus 8 machine-internal records\n' \
        "$catalog_count" "$help_count" >&2
    exit 1
fi

printf 'catalog check passed: help_models=%d machine_internal=8 catalog_records=%d\n' \
    "$help_count" "$catalog_count"
