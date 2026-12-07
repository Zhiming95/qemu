#include "bootrom_validate.h"

#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static int read_payload(const char *path, uint8_t *image, uint32_t offset,
                        uint32_t maximum, uint32_t type,
                        struct CyDescriptor *descriptor)
{
    FILE *file = fopen(path, "rb");
    struct stat st;
    uint64_t load;
    uint64_t entry;
    uint64_t limit;
    size_t size;
    uint8_t fdt_header[8];

    if (file == NULL) {
        fprintf(stderr, "%s: %s\n", path, strerror(errno));
        return -1;
    }
    if (fstat(fileno(file), &st) != 0 || !S_ISREG(st.st_mode) ||
        st.st_size <= 0 ||
        (uint64_t)st.st_size > maximum) {
        fprintf(stderr, "%s: invalid size\n", path);
        fclose(file);
        return -1;
    }
    size = (size_t)st.st_size;
    if (type == CY_IMAGE_FDT) {
        uint32_t fdt_size;

        if (fread(fdt_header, 1, sizeof(fdt_header), file) !=
                sizeof(fdt_header) || fseek(file, 0, SEEK_SET) != 0) {
            fprintf(stderr, "%s: invalid flattened device tree header\n", path);
            fclose(file);
            return -1;
        }
        fdt_size = ((uint32_t)fdt_header[4] << 24) |
                   ((uint32_t)fdt_header[5] << 16) |
                   ((uint32_t)fdt_header[6] << 8) | (uint32_t)fdt_header[7];
        if (fdt_size < 40 || fdt_size > size || fdt_size > maximum) {
            fprintf(stderr, "%s: invalid flattened device tree size\n", path);
            fclose(file);
            return -1;
        }
        size = fdt_size;
    }
    if (!cy_expected_image(type, &load, &entry, &limit) ||
        size > limit - load || offset > CY_BOOT0_SIZE - size ||
        fread(image + offset, 1, size, file) != size || ferror(file)) {
        fprintf(stderr, "%s: payload does not fit its fixed image window\n",
                path);
        fclose(file);
        return -1;
    }
    if (fclose(file) != 0) {
        fprintf(stderr, "%s: close failed\n", path);
        return -1;
    }
    descriptor->type = type;
    descriptor->flags = 0;
    descriptor->offset = offset;
    descriptor->length = (uint32_t)size;
    descriptor->load_address = load;
    descriptor->entry_address = entry;
    descriptor->crc32 = cy_crc32(image + offset, (uint32_t)size);
    descriptor->reserved = 0;
    return 0;
}

static int write_image(const char *path, const uint8_t *image)
{
    int fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0644);
    struct stat st;
    FILE *file;
    int result = 0;

    if (fd < 0) {
        fprintf(stderr, "%s: %s\n", path, strerror(errno));
        return -1;
    }
    if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode)) {
        fprintf(stderr, "%s: output is not a regular file\n", path);
        close(fd);
        unlink(path);
        return -1;
    }
    file = fdopen(fd, "wb");
    if (file == NULL) {
        fprintf(stderr, "%s: %s\n", path, strerror(errno));
        close(fd);
        unlink(path);
        return -1;
    }
    if (fwrite(image, 1, CY_BOOT0_SIZE, file) != CY_BOOT0_SIZE) {
        result = -1;
    }
    if (fclose(file) != 0) {
        result = -1;
    }
    if (result != 0) {
        fprintf(stderr, "%s: write failed\n", path);
        unlink(path);
        return -1;
    }
    return 0;
}

static void update_payload_crc(uint8_t *image, uint32_t index)
{
    uint8_t *wire = image + 32U + index * CY_DESC_SIZE;
    uint32_t offset = cy_get_le32(wire + 8);
    uint32_t length = cy_get_le32(wire + 12);

    cy_put_le32(wire + 32, cy_crc32(image + offset, length));
}

static void update_header_crc(uint8_t *image)
{
    cy_put_le32(image + CY_HEADER_CRC_OFFSET, 0);
    cy_put_le32(image + CY_HEADER_CRC_OFFSET, cy_header_crc32(image));
}

static int mutate_image(const char *source, const char *destination,
                        const char *mode)
{
    uint8_t *image = malloc(CY_BOOT0_SIZE);
    struct CyDescriptor descriptors[CY_IMAGE_COUNT];
    FILE *file;
    struct stat st;
    uint8_t *wire;
    uint32_t offset;
    int update_header = 0;

    if (image == NULL) {
        perror("malloc");
        return -1;
    }
    file = fopen(source, "rb");
    if (file == NULL) {
        fprintf(stderr, "%s: %s\n", source, strerror(errno));
        free(image);
        return -1;
    }
    if (fstat(fileno(file), &st) != 0 || !S_ISREG(st.st_mode) ||
        st.st_size != CY_BOOT0_SIZE ||
        fread(image, 1, CY_BOOT0_SIZE, file) != CY_BOOT0_SIZE ||
        ferror(file) || fclose(file) != 0) {
        fprintf(stderr, "%s: invalid boot0 image\n", source);
        free(image);
        return -1;
    }
    if (!cy_parse_manifest(image, descriptors)) {
        fprintf(stderr, "%s: source manifest is invalid\n", source);
        free(image);
        return -1;
    }
    if (strcmp(mode, "header") == 0) {
        image[0] ^= UINT8_C(1);
    } else if (strcmp(mode, "header-crc") == 0) {
        image[CY_HEADER_CRC_OFFSET] ^= UINT8_C(1);
    } else if (strcmp(mode, "spl") == 0 ||
               strcmp(mode, "firmware") == 0 ||
               strcmp(mode, "uboot") == 0 ||
               strcmp(mode, "fdt") == 0) {
        uint32_t index = strcmp(mode, "spl") == 0 ? 0U :
                         (strcmp(mode, "firmware") == 0 ? 1U :
                          (strcmp(mode, "uboot") == 0 ? 2U : 3U));

        offset = descriptors[index].offset;
        image[offset] ^= UINT8_C(1);
    } else if (strcmp(mode, "fdt-magic") == 0 ||
               strcmp(mode, "fdt-total-length") == 0) {
        offset = descriptors[3].offset;
        if (strcmp(mode, "fdt-magic") == 0) {
            image[offset] ^= UINT8_C(1);
        } else {
            image[offset + 4U] = 0;
            image[offset + 5U] = 0;
            image[offset + 6U] = 0;
            image[offset + 7U] = 39;
        }
        update_payload_crc(image, 3U);
        update_header = 1;
    } else if (strcmp(mode, "bounds") == 0) {
        wire = image + 32U;
        cy_put_le32(wire + 8, CY_BOOT0_SIZE - CY_BLOCK_SIZE);
        update_header = 1;
    } else if (strcmp(mode, "length") == 0) {
        wire = image + 32U;
        cy_put_le32(wire + 12,
                    (uint32_t)(CY_SPL_LIMIT - CY_SPL_BASE + 1U));
        update_header = 1;
    } else {
        fprintf(stderr, "unknown mutation mode: %s\n", mode);
        free(image);
        return -1;
    }
    if (update_header) {
        update_header_crc(image);
    }
    if (write_image(destination, image) != 0) {
        free(image);
        return -1;
    }
    free(image);
    return 0;
}

int main(int argc, char **argv)
{
    static const uint8_t magic[8] = { 'C', 'A', 'N', 'G', 'Y', 'A', 'O', '1' };
    const uint32_t types[CY_IMAGE_COUNT] = {
        CY_IMAGE_SPL, CY_IMAGE_OPENSBI, CY_IMAGE_UBOOT, CY_IMAGE_FDT,
    };
    uint8_t *image;
    struct CyDescriptor descriptors[CY_IMAGE_COUNT];
    uint32_t offset = CY_HEADER_SIZE;
    uint32_t i;
    const char *paths[CY_IMAGE_COUNT];

    if (argc == 5 && strcmp(argv[1], "--mutate") == 0) {
        return mutate_image(argv[2], argv[3], argv[4]) == 0 ? 0 : 1;
    }
    if (argc != 6) {
        fprintf(stderr,
                "usage: %s SPL OPENSBI UBOOT DTB BOOT0\n"
                "       %s --mutate SOURCE DESTINATION "
                "header|header-crc|spl|firmware|uboot|fdt|"
                "fdt-magic|fdt-total-length|bounds|length\n",
                argv[0], argv[0]);
        return 2;
    }
    if (cy_crc32((const uint8_t *)"123456789", 9) != UINT32_C(0xcbf43926)) {
        fprintf(stderr, "CRC32 known-vector validation failed\n");
        return 1;
    }
    paths[0] = argv[1];
    paths[1] = argv[2];
    paths[2] = argv[3];
    paths[3] = argv[4];
    image = calloc(1, CY_BOOT0_SIZE);
    if (image == NULL) {
        perror("calloc");
        return 1;
    }
    for (i = 0; i < CY_IMAGE_COUNT; i++) {
        uint32_t maximum = i == 0 ? (uint32_t)(CY_SPL_LIMIT - CY_SPL_BASE) :
                           (i == 1 ? (uint32_t)(CY_OPENSBI_LIMIT - CY_OPENSBI_BASE) :
                            (i == 2 ? (uint32_t)(CY_UBOOT_LIMIT - CY_UBOOT_BASE) :
                             (uint32_t)(CY_FDT_LIMIT - CY_FDT_BASE)));

        if (read_payload(paths[i], image, offset, maximum, types[i],
                         &descriptors[i]) != 0) {
            free(image);
            return 1;
        }
        offset = (offset + descriptors[i].length + CY_BLOCK_SIZE - 1) &
                 ~(CY_BLOCK_SIZE - 1);
    }
    memcpy(image, magic, sizeof(magic));
    cy_put_le32(image + 8, 1);
    cy_put_le32(image + 12, CY_HEADER_SIZE);
    cy_put_le32(image + 16, CY_BOOT0_SIZE);
    cy_put_le32(image + 20, CY_IMAGE_COUNT);
    cy_put_le32(image + CY_HEADER_CRC_OFFSET, 0);
    cy_put_le32(image + 28, 0);
    for (i = 0; i < CY_IMAGE_COUNT; i++) {
        uint8_t *wire = image + 32U + i * CY_DESC_SIZE;

        cy_put_le32(wire, descriptors[i].type);
        cy_put_le32(wire + 4, descriptors[i].flags);
        cy_put_le32(wire + 8, descriptors[i].offset);
        cy_put_le32(wire + 12, descriptors[i].length);
        cy_put_le64(wire + 16, descriptors[i].load_address);
        cy_put_le64(wire + 24, descriptors[i].entry_address);
        cy_put_le32(wire + 32, descriptors[i].crc32);
        cy_put_le32(wire + 36, descriptors[i].reserved);
    }
    cy_put_le32(image + CY_HEADER_CRC_OFFSET,
                cy_header_crc32(image));
    if (!cy_parse_manifest(image, descriptors)) {
        fprintf(stderr, "internal manifest validation failed\n");
        free(image);
        return 1;
    }
    if (!cy_valid_fdt(image + cy_get_le32(image + 32U + 3U * CY_DESC_SIZE + 8U),
                      cy_get_le32(image + 32U + 3U * CY_DESC_SIZE + 12U))) {
        fprintf(stderr, "DTB payload is not a bounded flattened device tree\n");
        free(image);
        return 1;
    }
    if (write_image(argv[5], image) != 0) {
        free(image);
        return 1;
    }
    for (i = 0; i < CY_IMAGE_COUNT; i++) {
        printf("type=%u offset=0x%08x length=%u load=0x%016llx crc32=%08x\n",
               descriptors[i].type, descriptors[i].offset,
               descriptors[i].length,
               (unsigned long long)descriptors[i].load_address,
               descriptors[i].crc32);
    }
    free(image);
    return 0;
}
