#!/usr/bin/env bash
set -euo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
repo_root=$(cd "$script_dir/.." && pwd)
QEMU_BIN="${1:-$repo_root/build/qemu-system-riscv64}"
QTEST_BIN="${2:-$repo_root/build/tests/qtest/cangyao-rv64-test}"
REGISTRY="${3:-$script_dir/cangyao-qtest-evidence.tsv}"
CATALOG="${4:-$script_dir/cangyao-model-catalog.tsv}"
MANIFEST="${5:-$repo_root/docs/cangyao-qemu-model-manifest.tsv}"
QTEST_SOURCE="${6:-$repo_root/tests/qtest/cangyao-rv64-test.c}"
RUNTIME_MATRIX="${7:-$script_dir/cangyao-runtime-admission.tsv}"

for required in "$QTEST_BIN" "$REGISTRY" "$CATALOG" "$MANIFEST" "$QTEST_SOURCE" "$RUNTIME_MATRIX"; do
    if [[ ! -e "$required" ]]; then
        printf 'error: required QTest evidence input does not exist: %s\n' "$required" >&2
        exit 1
    fi
done
if [[ ! -x "$QTEST_BIN" ]]; then
    printf 'error: QTest binary is not executable: %s\n' "$QTEST_BIN" >&2
    exit 1
fi

"$script_dir/check-cangyao-catalog.sh" "$QEMU_BIN" "$CATALOG" >/dev/null

registered=$(mktemp)
cleanup() {
    rm -f "$registered"
}
trap cleanup EXIT

QTEST_QEMU_BINARY="$QEMU_BIN" "$QTEST_BIN" -l |
    awk '/^# \/riscv64\/machine\/cangyao-rv64\// { print substr($0, 3) }' |
    LC_ALL=C sort -u > "$registered"

awk -F '\t' -v registered="$registered" -v source="$QTEST_SOURCE" \
    -v catalog="$CATALOG" -v manifest="$MANIFEST" -v matrix="$RUNTIME_MATRIX" '
BEGIN {
    expected_header = "device_name\tevidence_level\tfixture_type\tqtest_path\tfixture_symbol\tgraph_evidence\trationale"
    expected["machine-internal:aclint-mtimer"] = "/riscv64/machine/cangyao-rv64/msip_mtip|test_msip_mtip|CANGYAO_ACLINT_BASE"
    expected["machine-internal:aclint-swi"] = "/riscv64/machine/cangyao-rv64/msip_mtip|test_msip_mtip|CANGYAO_ACLINT_BASE"
    expected["machine-internal:aplic"] = "/riscv64/machine/cangyao-rv64/mmio_readable|test_mmio_readable|CANGYAO_APLIC"
    expected["machine-internal:dwc2-hosts"] = "/riscv64/machine/cangyao-rv64/p2_dwc2_instances|test_p2_dwc2_instances|CANGYAO_USB0_BASE"
    expected["machine-internal:imsic"] = "/riscv64/machine/cangyao-rv64/mmio_readable|test_mmio_readable|CANGYAO_IMSIC"
    expected["machine-internal:mgmt-rv32-cluster"] = "/riscv64/machine/cangyao-rv64/p5_management_npu_failure_recovery|test_p5_management_npu_failure_recovery|CANGYAO_MGMT_RESET_RECOVERY"
    expected["machine-internal:mgmt-shared-sram"] = "/riscv64/machine/cangyao-rv64/p5_management_topology_sram|test_p5_management_topology_sram|CANGYAO_MGMT_SRAM_BASE"
    expected["machine-internal:mgmt-mailbox"] = "/riscv64/machine/cangyao-rv64/p5_management_ddr_mailbox|test_p5_management_ddr_mailbox|CANGYAO_MGMT_MBOX_RESPONSE"
    expected["nvme"] = "/riscv64/machine/cangyao-rv64/p2_rk3588_count_parity|test_p2_rk3588_count_parity|0x00101b36"
    expected["virtio-serial-device"] = "/riscv64/machine/cangyao-rv64/p2_rk3588_count_parity|test_p2_rk3588_count_parity|virtio-serial-device"
    expected["virtio-serial-pci"] = "/riscv64/machine/cangyao-rv64/p2_rk3588_count_parity|test_p2_rk3588_count_parity|0x10031af4"
    expected["virtio-rng-device"] = "/riscv64/machine/cangyao-rv64/p2_rk3588_count_parity|test_p2_rk3588_count_parity|virtio-rng-device"
    expected["virtio-rng-pci"] = "/riscv64/machine/cangyao-rv64/p2_rk3588_count_parity|test_p2_rk3588_count_parity|0x10051af4"
    expected["virtio-tablet-device"] = "/riscv64/machine/cangyao-rv64/p2_rk3588_count_parity|test_p2_rk3588_count_parity|virtio-tablet-device"
    expected["virtio-tablet-pci"] = "/riscv64/machine/cangyao-rv64/p2_rk3588_count_parity|test_p2_rk3588_count_parity|0x10521af4"
    expected["ctucan_pci"] = "/riscv64/machine/cangyao-rv64/p2_rk3588_count_parity|test_p2_rk3588_count_parity|0xff001760"
    expected["ufs"] = "/riscv64/machine/cangyao-rv64/p2_rk3588_count_parity|test_p2_rk3588_count_parity|0x00131b36"
    expected["riscv-iommu-pci"] = "/riscv64/machine/cangyao-rv64/p2_rk3588_count_parity|test_p2_rk3588_count_parity|0x00141b36"
    expected["qemu-xhci"] = "/riscv64/machine/cangyao-rv64/p2_usb_xhci|test_p2_usb_xhci|qemu-xhci"
    expected["pcie-root-port"] = "/riscv64/machine/cangyao-rv64/p3_pcie_root_port_hotplug_bus|test_p3_pcie_root_port_hotplug_bus|cangyao-rp0"
    expected["sd-card"] = "/riscv64/machine/cangyao-rv64/p2_sdhci_data_irq|test_p2_sdhci_data_irq|SDHC"
    expected["virtio-crypto-device"] = "/riscv64/machine/cangyao-rv64/p2_virtio_crypto|test_p2_virtio_crypto|VIRTIO_CRYPTO"
    expected["virtio-crypto-pci"] = "/riscv64/machine/cangyao-rv64/p2_virtio_crypto|test_p2_virtio_crypto|VIRTIO_CRYPTO"
    expected["virtio-gpu-device"] = "/riscv64/machine/cangyao-rv64/p2_rk3588_count_parity|test_p2_rk3588_count_parity|virtio-gpu-device"
    expected["virtio-gpu-pci"] = "/riscv64/machine/cangyao-rv64/p2_rk3588_count_parity|test_p2_rk3588_count_parity|0x10501af4"
    expected["virtio-sound-device"] = "/riscv64/machine/cangyao-rv64/p2_rk3588_count_parity|test_p2_rk3588_count_parity|virtio-sound-device"
    expected["virtio-sound-pci"] = "/riscv64/machine/cangyao-rv64/p2_rk3588_count_parity|test_p2_rk3588_count_parity|0x10591af4"
    expected["at24c-eeprom"] = "/riscv64/machine/cangyao-rv64/p2_rk3588_count_parity|test_p2_rk3588_count_parity|at24c-eeprom"
    expected["pca9552"] = "/riscv64/machine/cangyao-rv64/p2_rk3588_count_parity|test_p2_rk3588_count_parity|pca9552"
    expected["tmp105"] = "/riscv64/machine/cangyao-rv64/p2_rk3588_count_parity|test_p2_rk3588_count_parity|tmp105"
    expected["w25q64"] = "/riscv64/machine/cangyao-rv64/p2_rk3588_count_parity|test_p2_rk3588_count_parity|w25q64"
}
FILENAME == registered { registered_path[$1] = 1; next }
FILENAME == source {
    if (match($0, /qtest_add_func\("\/machine\/cangyao-rv64\/[^"]+"/)) {
        path = substr($0, RSTART + 16, RLENGTH - 17)
        registrations["/riscv64" path] = 1
    }
    if (match($0, /^[[:space:]]*static void test_[A-Za-z0-9_]+\(void\)/)) {
        symbol = $0
        sub(/^[[:space:]]*static void /, "", symbol)
        sub(/\(void\).*/, "", symbol)
        symbols[symbol] = 1
        current_symbol = symbol
    }
    if (current_symbol != "") {
        fixture_text[current_symbol] = fixture_text[current_symbol] $0 "\n"
    }
    next
}
FILENAME == catalog {
    if (FNR > 2) {
        catalog_status[$1] = $2
    }
    next
}
FILENAME == manifest {
    if (FNR > 3) {
        manifest_qtest[$4] = $14
    }
    next
}
FILENAME == matrix {
    if (FNR > 2) {
        runtime_matrix[$1] = $3
    }
    next
}
FNR == 1 {
    if ($0 != "# cangyao-qtest-evidence-v1") {
        print "error: QTest evidence registry schema marker is invalid" > "/dev/stderr"
        failed = 1
    }
    next
}
FNR == 2 {
    if ($0 != expected_header || NF != 7) {
        print "error: QTest evidence registry header is invalid" > "/dev/stderr"
        failed = 1
    }
    next
}
{
    name = $1
    if (NF != 7 || name == "" || ++seen[name] != 1) {
        print "error: invalid or duplicate QTest evidence row for " name > "/dev/stderr"
        failed = 1
        next
    }
    if ($2 != "machine-construction-qtest" || $3 == "" || $6 == "" || $7 == "") {
        print "error: registry row " name " lacks machine-construction evidence fields" > "/dev/stderr"
        failed = 1
    }
    if (!(name in expected)) {
        print "error: registry row " name " is not an allowlisted exact evidence mapping" > "/dev/stderr"
        failed = 1
        next
    }
    split(expected[name], contract, "|")
    if ($4 != contract[1] || $5 != contract[2]) {
        print "error: registry row " name " does not use its exact fixture mapping" > "/dev/stderr"
        failed = 1
    }
    if (!($4 in registered_path)) {
        print "error: registry row " name " names unregistered QTest path " $4 > "/dev/stderr"
        failed = 1
    }
    if (!($4 in registrations) || !($5 in symbols)) {
        print "error: registry row " name " lacks static QTest registration/source mapping" > "/dev/stderr"
        failed = 1
    }
    if (index(fixture_text[$5], contract[3]) == 0) {
        print "error: registry fixture for " name " does not contain its required graph marker " contract[3] > "/dev/stderr"
        failed = 1
    }
    if (catalog_status[name] != "machine_wired") {
        print "error: registry row " name " is not machine_wired in the catalog" > "/dev/stderr"
        failed = 1
    }
    if (manifest_qtest[name] != $4) {
        print "error: registry/manifest QTest mismatch for " name > "/dev/stderr"
        failed = 1
    }
    exact_count++
}
END {
    for (name in expected) {
        if (!(name in seen)) {
            print "error: machine_wired catalog record lacks exact QTest registry evidence: " name > "/dev/stderr"
            failed = 1
        }
    }
    for (name in runtime_matrix) {
        if (!(runtime_matrix[name] in registered_path)) {
            print "error: runtime matrix names an unregistered QTest path for " name > "/dev/stderr"
            failed = 1
        }
        if (catalog_status[name] != "runtime_optional" ||
            manifest_qtest[name] != runtime_matrix[name]) {
            print "error: runtime matrix/catalog/manifest mismatch for " name > "/dev/stderr"
            failed = 1
        }
        runtime_count++
    }
    for (name in catalog_status) {
        if (catalog_status[name] == "machine_wired" && !(name in seen)) {
            print "error: machine_wired catalog record has no QTest evidence: " name > "/dev/stderr"
            failed = 1
        }
        if (catalog_status[name] != "machine_wired" && name in seen) {
            print "error: non-machine_wired catalog record has an unsupported exact QTest claim: " name > "/dev/stderr"
            failed = 1
        }
        if (!(name in seen) && manifest_qtest[name] != "-" &&
            manifest_qtest[name] != runtime_matrix[name]) {
            print "error: manifest has an unregistered or aliased QTest claim for " name > "/dev/stderr"
            failed = 1
        }
        if (!(name in seen) && catalog_status[name] == "runtime_optional" &&
            !(name in runtime_matrix)) {
            unverified_runtime++
        }
        if (!(name in seen) && catalog_status[name] == "external_dependency") {
            external_without_self_contained++
        }
        if (!(name in seen) && catalog_status[name] == "not_applicable") {
            topology_only++
        }
    }
    if (failed) {
        exit 1
    }
    printf "QTest evidence check passed: exact_machine_wired=%d runtime_optional_admission=%d runtime_optional_unverified=%d external_without_self_contained=%d not_applicable=%d\n", exact_count, runtime_count, unverified_runtime, external_without_self_contained, topology_only
}
' "$registered" "$QTEST_SOURCE" "$CATALOG" "$MANIFEST" "$RUNTIME_MATRIX" "$REGISTRY"
