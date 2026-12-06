// Copies a Connect IQ .prg into Garmin/Apps on the first MTP device.
#include <libmtp.h>
#include <stdio.h>
#include <string.h>
#include <strings.h>
#include <stdlib.h>
#include <sys/stat.h>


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

static LIBMTP_folder_t *child(LIBMTP_folder_t *f, const char *name) {
    for (; f; f = f->sibling) if (f->name && strcasecmp(f->name, name) == 0) return f;
    return NULL;
}

int main(int argc, char **argv) {
    if (argc != 3 && argc != 4) { fprintf(stderr, "usage: mtpcopy <local file> <remote name> [subfolder of Garmin/Apps]\n"); return 2; }
    struct stat st;
    if (stat(argv[1], &st) != 0) { perror("stat"); return 2; }
    LIBMTP_Init();
    LIBMTP_mtpdevice_t *dev = open_garmin();
    if (!dev) { printf("NO_DEVICE\n"); return 1; }
    LIBMTP_folder_t *folders = LIBMTP_Get_Folder_List(dev);
    LIBMTP_folder_t *garmin = child(folders, "Garmin");
    LIBMTP_folder_t *apps = garmin ? child(garmin->child, "Apps") : NULL;
    if (!apps) { printf("NO_APPS_FOLDER\n"); LIBMTP_Release_Device(dev); return 1; }
    if (argc == 4) {
        apps = child(apps->child, argv[3]);
        if (!apps) { printf("NO_SUBFOLDER %s\n", argv[3]); LIBMTP_Release_Device(dev); return 1; }
    }
    printf("Apps folder id=%u storage=%u\n", apps->folder_id, apps->storage_id);

    LIBMTP_file_t *existing = LIBMTP_Get_Files_And_Folders(dev, apps->storage_id, apps->folder_id);
    for (LIBMTP_file_t *f = existing; f; f = f->next) {
        if (strcasecmp(f->filename, argv[2]) == 0) {
            int del = LIBMTP_Delete_Object(dev, f->item_id);
            printf("removed old %s (id=%u): %s\n", f->filename, f->item_id, del == 0 ? "ok" : "FAILED");
            if (del != 0) { LIBMTP_Dump_Errorstack(dev); LIBMTP_Release_Device(dev); return 1; }
        }
    }
    while (existing) { LIBMTP_file_t *next = existing->next; LIBMTP_destroy_file_t(existing); existing = next; }

    LIBMTP_file_t *file = LIBMTP_new_file_t();
    file->filename = strdup(argv[2]);
    file->filesize = st.st_size;
    file->filetype = LIBMTP_FILETYPE_UNKNOWN;
    file->parent_id = apps->folder_id;
    file->storage_id = apps->storage_id;
    int ret = LIBMTP_Send_File_From_File(dev, argv[1], file, NULL, NULL);
    if (ret != 0) {
        printf("SEND_FAILED\n");
        LIBMTP_Dump_Errorstack(dev);
    } else {
        printf("SENT object id=%u size=%llu\n", file->item_id, (unsigned long long)st.st_size);
    }
    LIBMTP_destroy_file_t(file);
    LIBMTP_destroy_folder_t(folders);
    LIBMTP_Release_Device(dev);
    return ret == 0 ? 0 : 1;
}
