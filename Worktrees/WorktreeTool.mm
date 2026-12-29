// Measure allocated file blocks in one checkout using macOS bulk metadata reads.
// Do not follow symlinks or cross mount points. Never read file contents.
#import <Foundation/Foundation.h>
#include <algorithm>
#include <cstdio>
#include <cstring>
#include <fcntl.h>
#include <memory>
#include <string>
#include <sys/attr.h>
#include <sys/stat.h>
#include <sys/vnode.h>
#include <unistd.h>
#include <unordered_set>
#include <vector>

struct __attribute__((packed, aligned(4))) Entry {
    uint32_t length;
    attribute_set_t attrs;
    attrreference_t name;
    dev_t device;
    fsobj_type_t type;
    timespec modified;
    uint32_t flags;
    uint64_t inode;
    uint32_t links;
    off_t allocated;
};

struct Scan {
    std::unordered_set<uint64_t> linked;
    unsigned long long bytes = 0;
    long long modified = 0;
    int errors = 0, nested = 0, offline = 0;
    dev_t device;
    static constexpr size_t cap = 128 * 1024;
    std::unique_ptr<char[]> data{new char[cap]};
    void walk(int fd, int depth) {
        if (depth > 512) {
            ++errors;
            return;
        }
        struct attrlist attrs = {};
        attrs.bitmapcount = ATTR_BIT_MAP_COUNT;
        attrs.commonattr = ATTR_CMN_RETURNED_ATTRS | ATTR_CMN_NAME | ATTR_CMN_DEVID | ATTR_CMN_OBJTYPE |
                           ATTR_CMN_MODTIME | ATTR_CMN_FLAGS | ATTR_CMN_FILEID;
        attrs.fileattr = ATTR_FILE_LINKCOUNT | ATTR_FILE_ALLOCSIZE;
        std::vector<std::string> children;
        while (true) {
            int count = getattrlistbulk(fd, &attrs, data.get(), cap, FSOPT_PACK_INVAL_ATTRS);
            if (count < 0) {
                ++errors;
                return;
            }
            if (count == 0)
                break;
            auto p = data.get();
            for (int i = 0; i < count; ++i) {
                auto &entry = *reinterpret_cast<Entry *>(p);
                auto name = reinterpret_cast<const char *>(&entry.name) + entry.name.attr_dataoffset;
                p += entry.length;
                if ((entry.attrs.commonattr & attrs.commonattr) != attrs.commonattr ||
                    entry.device != device) {
                    ++errors;
                    continue;
                }
                if (strcmp(name, ".git") == 0 && depth > 0) {
                    ++nested;
                    continue;
                }
                if (entry.flags & SF_DATALESS) {
                    ++offline;
                    continue;
                }
                if (entry.type == VDIR) {
                    children.emplace_back(name);
                    continue;
                }
                if (entry.type != VREG && entry.type != VLNK)
                    continue;
                modified = std::max(modified, (long long)entry.modified.tv_sec);
                if ((entry.attrs.fileattr & attrs.fileattr) != attrs.fileattr) {
                    struct stat st = {};
                    if (fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW)) {
                        ++errors;
                        continue;
                    }
                    if (st.st_nlink <= 1 || linked.insert(st.st_ino).second)
                        bytes += st.st_blocks * 512;
                } else if (entry.links <= 1 || linked.insert(entry.inode).second) {
                    bytes += entry.allocated;
                }
            }
        }
        for (auto &child : children) {
            int next = openat(fd, child.c_str(), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
            if (next < 0) {
                ++errors;
                continue;
            }
            struct stat st = {};
            if (fstat(next, &st) || st.st_dev != device)
                ++errors;
            else
                walk(next, depth + 1);
            close(next);
        }
    }
};
// Only a completed recovery package can be handed to Finder Trash.
static int trashPackage(const char *path) {
    NSFileManager *files = NSFileManager.defaultManager;
    NSString *folder = [files stringWithFileSystemRepresentation:path length:strlen(path)];
    struct stat st;
    if (![folder.lastPathComponent hasPrefix:@"Worktree - "] || lstat(path, &st) || !S_ISDIR(st.st_mode) ||
        st.st_uid != getuid())
        return 2;
    for (NSString *item in @[ @"Files", @"Recovery.txt", @"Checkout pointer.txt", @"Git metadata" ]) {
        if (![files fileExistsAtPath:[folder stringByAppendingPathComponent:item]])
            return 2;
    }
    NSError *error = nil;
    if ([files trashItemAtURL:[NSURL fileURLWithPath:folder isDirectory:YES]
             resultingItemURL:nil
                        error:&error])
        return 0;
    fprintf(stderr, "%s", error.localizedDescription.UTF8String);
    return 1;
}

int main(int argc, char **argv) {
    if (argc == 3 && !strcmp(argv[1], "--trash-package")) {
        @autoreleasepool {
            return trashPackage(argv[2]);
        }
    }
    if (argc != 2)
        return 1;
    int fd = open(argv[1], O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW);
    struct stat st = {};
    if (fd < 0 || fstat(fd, &st))
        return 2;
    Scan scan;
    scan.device = st.st_dev;
    scan.walk(fd, 0);
    close(fd);
    printf("%llu %lld %d %d %d\n", scan.bytes, scan.modified, scan.errors, scan.nested, scan.offline);
}
