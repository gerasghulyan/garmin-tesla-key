// Lists files in Garmin/Apps on the first MTP device; with "--delete-id N" deletes object N.
#include <libmtp.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// The first connected Garmin device (USB vendor 0x091e), so a phone or camera on the same Mac
// is never written to.
static LIBMTP_mtpdevice_t *open_garmin(void) {
    LIBMTP_raw_device_t *raw = NULL;
    int count = 0;
    if (LIBMTP_Detect_Raw_Devices(&raw, &count) != LIBMTP_ERROR_NONE) return NULL;
    LIBMTP_mtpdevice_t *dev = NULL;
    for (int i = 0; i < count && !dev; i++)
        if (raw[i].device_entry.vendor_id == 0x091e) dev = LIBMTP_Open_Raw_Device(&raw[i]);
    free(raw);
    return dev;
}

int main(int argc, char **argv) {
    LIBMTP_Init();
    LIBMTP_mtpdevice_t *dev = open_garmin();
    if (!dev) { printf("NO_DEVICE\n"); return 1; }
    if (argc == 3 && strcmp(argv[1], "--delete-id") == 0) {
        uint32_t id = (uint32_t)strtoul(argv[2], NULL, 10);
        int r = LIBMTP_Delete_Object(dev, id);
        printf("delete %u: %s\n", id, r == 0 ? "ok" : "FAILED");
        if (r) LIBMTP_Dump_Errorstack(dev);
        LIBMTP_Release_Device(dev);
        return r ? 1 : 0;
    }
    LIBMTP_file_t *files = LIBMTP_Get_Filelisting_With_Callback(dev, NULL, NULL);
    for (LIBMTP_file_t *f = files; f; f = f->next)
        printf("%u\t%u\t%llu\t%s\n", f->item_id, f->parent_id, (unsigned long long)f->filesize, f->filename);
    LIBMTP_Release_Device(dev);
    return 0;
}
