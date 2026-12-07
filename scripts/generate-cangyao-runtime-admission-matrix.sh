#!/usr/bin/env bash
set -euo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
catalog=${1:-"$script_dir/cangyao-model-catalog.tsv"}

if [[ ! -f $catalog ]]; then
    printf 'error: catalog does not exist: %s\n' "$catalog" >&2
    exit 1
fi

printf '# cangyao-runtime-admission-matrix-v1\n'
printf 'device_name\tfixture\tqtest_path\tadmission_boundary\n'
awk -F '\t' '
    NR <= 2 || $2 != "runtime_optional" { next }
    $4 == "SSI child" { fixture = "ssi" }
    $4 == "PCIe endpoint" { fixture = "pcie" }
    $4 == "USB child" { fixture = "usb" }
    $4 == "I2C child" { fixture = "i2c" }
    $4 == "SD child" { fixture = "sd" }
    $4 == "IDE child" { fixture = "ide" }
    $4 == "HDA child" { fixture = "hda" }
    $4 == "virtio proxy child" { fixture = "virtio" }
    $4 == "virtio-serial child" { fixture = "virtio-serial" }
    $4 == "SCSI child" { fixture = "scsi" }
    $4 == "UFS child" { fixture = "ufs" }
    $4 == "NVMe support object" { fixture = "nvme-subsys" }
    $4 == "NVMe child" { fixture = "nvme-ns" }
    $4 == "IndustryPack child" { fixture = "industrypack" }
    fixture == "" {
        printf "error: no runtime admission fixture for %s (%s)\n", $1, $4 > "/dev/stderr"
        failed = 1
        next
    }
    {
        print $1 "\t" fixture "\t/riscv64/machine/cangyao-rv64/p3_runtime_admission\tQEMU construction and qtree admission only"
    }
    END { exit failed }
' "$catalog" | LC_ALL=C sort -t $'\t' -k1,1
