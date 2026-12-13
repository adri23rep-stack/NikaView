// Experimental GPL-3.0 integration adapter for original PoCs.
// Original authors: Taj C (forcequitOS/worse_query) and Simon Münch (lostfnm/hotd0g).
// All file mutations are initiated by the person using Takopi.
#import "TakopiSandboxBridge.h"
#import "worse_query.h"
#import "Hotd0gShim.h"
#import "WQHexViewerHelpers.h"
#import <fcntl.h>
#import <limits.h>
#import <sys/stat.h>
#import <unistd.h>
#import <errno.h>

static NSString *TPPath(NSString *raw) {
    NSString *path = [raw stringByStandardizingPath];
    if ([path isEqualToString:@"/var"] || [path hasPrefix:@"/var/"])
        path = [@"/private" stringByAppendingString:path];
    return path;
}

static BOOL TPCovers(NSString *path) {
    NSArray<NSString *> *roots = @[
        @"/private/var/mobile/Containers",
        @"/private/var/mobile/Media",
        @"/private/var/mobile/Library",
        @"/private/var/containers/Data/System",
        @"/private/var/containers/Shared/SystemGroup"
    ];
    for (NSString *root in roots)
        if ([path isEqualToString:root] || [path hasPrefix:[root stringByAppendingString:@"/"]])
            return YES;
    return NO;
}

static BOOL TPIsProtectedRoot(NSString *path) {
    return [@[@"/private/var/mobile/Containers", @"/private/var/mobile/Media",
              @"/private/var/mobile/Library", @"/private/var/containers/Data/System",
              @"/private/var/containers/Shared/SystemGroup"] containsObject:path];
}

// Reject symlinks in the path *within* its sandbox-accessible root.
// The final component may be missing for a new file or folder.
static BOOL TPNoLinkedComponents(NSString *path, BOOL mayCreate) {
    NSString *root = nil;
    for (NSString *candidate in @[@"/private/var/mobile/Containers",
        @"/private/var/mobile/Media", @"/private/var/mobile/Library",
        @"/private/var/containers/Data/System",
        @"/private/var/containers/Shared/SystemGroup"]) {
        if ([path isEqualToString:candidate] ||
            [path hasPrefix:[candidate stringByAppendingString:@"/"]]) {
            if (!root || candidate.length > root.length) root = candidate;
        }
    }
    if (!root) return NO;
    NSString *current = root;
    struct stat st = {0};
    if (lstat(current.fileSystemRepresentation, &st) != 0 || S_ISLNK(st.st_mode))
        return NO;
    NSString *suffix = [path substringFromIndex:root.length];
    NSArray<NSString *> *parts = [suffix componentsSeparatedByString:@"/"];
    NSUInteger index = 0;
    for (NSString *part in parts) {
        if (!part.length) continue;
        index++;
        if ([part isEqualToString:@"."] || [part isEqualToString:@".."]) return NO;
        current = [current stringByAppendingPathComponent:part];
        if (lstat(current.fileSystemRepresentation, &st) != 0) {
            BOOL isLast = index == parts.count - 1 || [current isEqualToString:path];
            return mayCreate && isLast && errno == ENOENT;
        }
        if (S_ISLNK(st.st_mode)) return NO;
    }
    return YES;
}

static NSDictionary *TPErr(NSString *reason) {
    return @{ @"ok": @NO, @"error": reason ?: @"Acceso no disponible" };
}
static NSDictionary *TPError(NSError *error) {
    return TPErr(error.localizedDescription ?: @"Operación fallida");
}
static BOOL TPNoLinks(NSString *path) {
    struct stat info;
    if (lstat(path.fileSystemRepresentation, &info) != 0) return YES;
    return !S_ISLNK(info.st_mode);
}
static BOOL TPReadable(NSString *path) {
    return access(path.fileSystemRepresentation, R_OK) == 0;
}
static BOOL TPListable(NSString *path) {
    NSFileManager *fm = NSFileManager.defaultManager;
    return [fm contentsOfDirectoryAtPath:path error:nil] != nil;
}
static BOOL TPWriteable(NSString *path) {
    return access(path.fileSystemRepresentation, W_OK) == 0;
}
static NSString *const TPGroupKey = @"Takopi.iOS27.dedicatedAppGroup";

@implementation TakopiSandboxBridge

+ (void)setDedicatedAppGroup:(NSString *)group {
    NSString *value = [group stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (![value hasPrefix:@"group."] || [value.lowercaseString rangeOfString:@"takopi"].location == NSNotFound)
        value = @"";
    [NSUserDefaults.standardUserDefaults setObject:value forKey:TPGroupKey];
}
+ (NSString *)dedicatedAppGroup {
    return [NSUserDefaults.standardUserDefaults stringForKey:TPGroupKey] ?: @"";
}

+ (NSDictionary *)grant:(NSString *)raw {
    NSString *path = TPPath(raw);
    if (!TPCovers(path)) return TPErr(@"La ruta está fuera del alcance publicado de estos métodos.");
    if (!TPNoLinks(path)) return TPErr(@"Por seguridad no seguimos enlaces simbólicos.");
    if (TPListable(path) || TPReadable(path))
        return @{ @"ok": @YES, @"method": @"iOS" };

    // The original worse_query PoC temporarily replaces Library/Caches in its
    // App Group. NEVER invoke it with a host app's group or an unknown group.
    // An explicitly configured, dedicated Takopi group is required.
    NSString *group = self.dedicatedAppGroup;
    NSInteger version = NSProcessInfo.processInfo.operatingSystemVersion.majorVersion;
    if (group.length && (version == 26 || version == 27) &&
        [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:group]) {
        int64_t h = worse_query(path, group, version == 26, false);
        if (h >= 0 && (TPReadable(path) || TPListable(path)))
            return @{ @"ok": @YES, @"method": @"worse_query" };
        if (h >= 0) worse_query_release(h);
    }

    NSDictionary *result = nil;
    if ([path hasPrefix:@"/private/var/mobile/Containers/"] ||
        [path isEqualToString:@"/private/var/mobile/Containers"] ||
        [path hasPrefix:@"/private/var/mobile/Media/"] ||
        [path isEqualToString:@"/private/var/mobile/Media"]) {
        result = hd_photos_grant(path);
    } else if ([path hasPrefix:@"/private/var/mobile/Library/"] ||
               [path isEqualToString:@"/private/var/mobile/Library"]) {
        result = hd_fid_grant(path);
    }
    if (![result[@"ok"] boolValue]) result = hd_grant(path);
    if (TPReadable(path) || TPListable(path))
        return @{ @"ok": @YES, @"method": @"hotd0g" };

    NSString *problem = result[@"error"] ?: @"No se pudo conceder el acceso.";
    return TPErr([NSString stringWithFormat:@"%@ (Comprueba FileProvider en iOS 27 y la firma de la app.)", problem]);
}

+ (NSDictionary *)statusForPath:(NSString *)raw {
    NSString *path = TPPath(raw);
    if (!TPCovers(path)) return TPErr(@"Ruta no admitida.");
    @synchronized(self) {
        NSDictionary *r = [self grant:path];
        if (![r[@"ok"] boolValue]) return r;
        struct stat st;
        if (lstat(path.fileSystemRepresentation, &st) != 0)
            return TPErr([NSString stringWithFormat:@"No se pudo consultar la ruta (errno %d).", errno]);
        return @{ @"ok": @YES, @"path": path,
                  @"isDirectory": @(S_ISDIR(st.st_mode)),
                  @"canWrite": @(TPWriteable(path)),
                  @"method": r[@"method"] ?: @"iOS" };
    }
}

+ (NSDictionary *)listAtPath:(NSString *)raw {
    NSString *path = TPPath(raw);
    @synchronized(self) {
        NSDictionary *g = [self grant:path];
        if (![g[@"ok"] boolValue]) return g;
        NSError *error = nil;
        NSArray<NSURL *> *urls = [NSFileManager.defaultManager contentsOfDirectoryAtURL:
            [NSURL fileURLWithPath:path isDirectory:YES]
            includingPropertiesForKeys:@[NSURLIsDirectoryKey, NSURLIsSymbolicLinkKey, NSURLFileSizeKey]
            options:0 error:&error];
        if (!urls) return TPError(error);
        NSMutableArray *items = [NSMutableArray new];
        NSArray *ordered = [urls sortedArrayUsingComparator:^NSComparisonResult(NSURL *a, NSURL *b) {
            return [a.lastPathComponent localizedStandardCompare:b.lastPathComponent];
        }];
        for (NSURL *url in ordered) {
            if (items.count >= 500) break;
            NSNumber *directory = nil, *symbolic = nil, *fileSize = nil;
            NSDate *modified = nil;
            [url getResourceValue:&directory forKey:NSURLIsDirectoryKey error:nil];
            [url getResourceValue:&symbolic forKey:NSURLIsSymbolicLinkKey error:nil];
            [url getResourceValue:&fileSize forKey:NSURLFileSizeKey error:nil];
            [url getResourceValue:&modified forKey:NSURLContentModificationDateKey error:nil];
            [items addObject:@{ @"name": url.lastPathComponent,
                                @"path": url.path,
                                @"isDirectory": directory ?: @NO,
                                @"isSymbolicLink": symbolic ?: @NO,
                                @"size": fileSize ?: @0,
                                @"modified": modified ? @([modified timeIntervalSince1970]) : @0 }];
        }
        return @{ @"ok": @YES, @"items": items, @"truncated": @(urls.count > 500),
                  @"path": path, @"method": g[@"method"] ?: @"iOS" };
    }
}

+ (NSDictionary *)readTextAtPath:(NSString *)raw {
    NSString *path = TPPath(raw);
    @synchronized(self) {
        NSDictionary *g = [self grant:path];
        if (![g[@"ok"] boolValue]) return g;
        if (!TPNoLinks(path)) return TPErr(@"No se editan enlaces simbólicos.");
        NSError *error = nil;
        NSDictionary *attr = [NSFileManager.defaultManager attributesOfItemAtPath:path error:&error];
        if (!attr) return TPError(error);
        if ([attr[NSFileSize] unsignedLongLongValue] > 1024 * 1024)
            return TPErr(@"El editor de texto está limitado a archivos de 1 MB. Usa la opción de copia para archivos grandes.");
        NSData *data = [NSData dataWithContentsOfFile:path options:0 error:&error];
        if (!data) return TPError(error);
        NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        if (!text) return TPErr(@"Archivo binario; no se puede editar como UTF-8.");
        return @{ @"ok": @YES, @"text": text, @"method": g[@"method"] ?: @"iOS" };
    }
}


+ (NSDictionary *)infoAtPath:(NSString *)raw {
    NSString *path = TPPath(raw);
    @synchronized(self) {
        NSDictionary *grant = [self grant:path];
        if (![grant[@"ok"] boolValue]) return grant;
        struct stat st;
        if (lstat(path.fileSystemRepresentation, &st) != 0)
            return TPErr([NSString stringWithFormat:@"No se puede leer información (%d).", errno]);
        return @{ @"ok": @YES, @"name": path.lastPathComponent,
                  @"path": path, @"size": @((unsigned long long)st.st_size),
                  @"directory": @(S_ISDIR(st.st_mode)), @"symlink": @(S_ISLNK(st.st_mode)),
                  @"owner": @(st.st_uid), @"group": @(st.st_gid),
                  @"permissions": [NSString stringWithFormat:@"%03o", st.st_mode & 0777],
                  @"inode": @((unsigned long long)st.st_ino),
                  @"modified": @((double)st.st_mtimespec.tv_sec),
                  @"created": @((double)st.st_birthtimespec.tv_sec),
                  @"canWrite": @(TPWriteable(path)),
                  @"method": grant[@"method"] ?: @"iOS" };
    }
}

+ (NSDictionary *)readHexAtPath:(NSString *)raw offsetText:(NSString *)offsetText {
    NSString *path = TPPath(raw);
    @synchronized(self) {
        if (!TPNoLinks(path)) return TPErr(@"No se siguen enlaces simbólicos.");
        NSDictionary *grant = [self grant:path];
        if (![grant[@"ok"] boolValue]) return grant;
        unsigned long long offset = 0;
        if (!WQHexParseOffset(offsetText, &offset) || offset > LLONG_MAX)
            return TPErr(@"Offset inválido: usa un número decimal o 0x hexadecimal.");
        int fd = open(path.fileSystemRepresentation, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
        if (fd < 0) return TPErr([NSString stringWithFormat:@"No se puede abrir archivo (%d).", errno]);
        struct stat st;
        if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode)) {
            close(fd);
            return TPErr(@"El visor hexadecimal solo acepta archivos normales.");
        }
        if (offset > (unsigned long long)st.st_size) {
            close(fd);
            return TPErr(@"El offset supera el tamaño del archivo.");
        }
        uint8_t bytes[256] = {0};
        ssize_t count = pread(fd, bytes, sizeof(bytes), (off_t)offset);
        close(fd);
        if (count < 0) return TPErr([NSString stringWithFormat:@"Error leyendo el archivo (%d).", errno]);
        NSMutableString *result = [NSMutableString new];
        for (ssize_t i = 0; i < count; i += 16) {
            [result appendFormat:@"%08llX  ", offset + (unsigned long long)i];
            for (ssize_t j = 0; j < 16; j++) {
                if (i + j < count) [result appendFormat:@"%02X ", bytes[i+j]];
                else [result appendString:@"   "];
            }
            [result appendString:@" |"];
            for (ssize_t j = 0; j < 16 && i+j < count; j++) {
                uint8_t byte = bytes[i+j];
                [result appendFormat:@"%c", (byte >= 32 && byte < 127) ? byte : '.'];
            }
            [result appendString:@"|\n"];
        }
        return @{ @"ok": @YES, @"text": result,
                  @"size": @((unsigned long long)st.st_size),
                  @"offset": @(offset), @"read": @(count),
                  @"method": grant[@"method"] ?: @"iOS" };
    }
}

// WQFiles-inspired, read-only plist inspection. Bounded to 2 MB and 400 rows.
+ (NSDictionary *)readPlistAtPath:(NSString *)raw {
    NSString *path = TPPath(raw);
    @synchronized(self) {
        if (!TPNoLinks(path)) return TPErr(@"No se siguen enlaces simbólicos.");
        NSDictionary *granted = [self grant:path];
        if (![granted[@"ok"] boolValue]) return granted;
        NSError *error = nil;
        NSDictionary *attr = [NSFileManager.defaultManager attributesOfItemAtPath:path error:&error];
        if (!attr) return TPError(error);
        if ([attr[NSFileSize] unsignedLongLongValue] > 2 * 1024 * 1024)
            return TPErr(@"El inspector está limitado a archivos plist de hasta 2 MB.");
        NSData *data = [NSData dataWithContentsOfFile:path options:0 error:&error];
        if (!data) return TPError(error);
        NSPropertyListFormat format = NSPropertyListXMLFormat_v1_0;
        id root = [NSPropertyListSerialization propertyListWithData:data
                options:NSPropertyListImmutable format:&format error:&error];
        if (!root) return TPError(error);
        NSMutableArray *rows = [NSMutableArray new];
        NSMutableArray<NSDictionary *> *stack = [NSMutableArray new];
        [stack addObject:@{ @"name": path.lastPathComponent,
                            @"value": root, @"depth": @0 }];
        BOOL truncated = NO;
        while (stack.count > 0) {
            NSDictionary *next = stack.lastObject;
            [stack removeLastObject];
            id value = next[@"value"];
            NSUInteger depth = [next[@"depth"] unsignedIntegerValue];
            NSString *key = next[@"name"];
            BOOL dictionary = [value isKindOfClass:NSDictionary.class];
            BOOL array = [value isKindOfClass:NSArray.class];
            NSString *kind = dictionary ? @"Diccionario" : array ? @"Lista" :
                             [value isKindOfClass:NSString.class] ? @"Texto" :
                             [value isKindOfClass:NSDate.class] ? @"Fecha" :
                             [value isKindOfClass:NSData.class] ? @"Datos" :
                             [value isKindOfClass:NSNumber.class] ? @"Número" : @"Otro";
            NSString *description = @"";
            if (dictionary) description = [NSString stringWithFormat:@"%lu claves", (unsigned long)[value count]];
            else if (array) description = [NSString stringWithFormat:@"%lu elementos", (unsigned long)[value count]];
            else if ([value isKindOfClass:NSData.class]) description = [NSString stringWithFormat:@"%lu bytes", (unsigned long)[value length]];
            else if ([value isKindOfClass:NSString.class]) description = value;
            else description = [value description] ?: @"";
            if (description.length > 300) description = [[description substringToIndex:300] stringByAppendingString:@"…"];
            [rows addObject:@{ @"name": key ?: @"", @"type": kind,
                               @"description": description, @"depth": @(depth) }];
            if (rows.count >= 400) { truncated = stack.count > 0 || dictionary || array; break; }
            if (depth >= 10) continue;
            if (dictionary) {
                NSArray *keys = [[(NSDictionary *)value allKeys] sortedArrayUsingComparator:^NSComparisonResult(id a, id b) {
                    return [[a description] localizedStandardCompare:[b description]];
                }];
                for (id subkey in keys.reverseObjectEnumerator)
                    [stack addObject:@{ @"name": [subkey description],
                                        @"value": [(NSDictionary *)value objectForKey:subkey],
                                        @"depth": @(depth + 1) }];
            } else if (array) {
                NSArray *values = (NSArray *)value;
                for (NSInteger index = values.count - 1; index >= 0; index--)
                    [stack addObject:@{ @"name": [NSString stringWithFormat:@"[%ld]", (long)index],
                                        @"value": values[(NSUInteger)index],
                                        @"depth": @(depth + 1) }];
            }
        }
        NSString *formatName = format == NSPropertyListBinaryFormat_v1_0 ? @"Binario" :
                               format == NSPropertyListXMLFormat_v1_0 ? @"XML" : @"OpenStep";
        return @{ @"ok": @YES, @"rows": rows,
                  @"format": formatName, @"truncated": @(truncated),
                  @"method": granted[@"method"] ?: @"iOS" };
    }
}

+ (NSString *)backupPathFor:(NSString *)path error:(NSError **)error {
    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    NSString *dir = [docs stringByAppendingPathComponent:@"TakopiSystemBackups"];
    if (![NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:error])
        return nil;
    NSString *name = [NSString stringWithFormat:@"%@-%@", NSUUID.UUID.UUIDString, path.lastPathComponent];
    NSString *target = [dir stringByAppendingPathComponent:name];
    if (![NSFileManager.defaultManager copyItemAtPath:path toPath:target error:error]) return nil;
    return target;
}

+ (NSDictionary *)writeText:(NSString *)text toPath:(NSString *)raw {
    NSString *path = TPPath(raw);
    @synchronized(self) {
        if (!TPCovers(path) || !TPNoLinks(path)) return TPErr(@"Ruta no admitida o enlace simbólico.");
        NSString *parent = path.stringByDeletingLastPathComponent;
        NSDictionary *g = [self grant:parent];
        if (![g[@"ok"] boolValue]) return g;
        g = [self grant:path];
        if (![g[@"ok"] boolValue]) return g;
        NSData *data = [text dataUsingEncoding:NSUTF8StringEncoding];
        if (data.length > 1024 * 1024) return TPErr(@"Archivo mayor a 1 MB.");
        NSError *error = nil;
        NSString *backup = [self backupPathFor:path error:&error];
        if (!backup) return TPError(error);
        if (!TPNoLinkedComponents(path, NO)) return TPErr(@"Ruta enlazada: no se guardó el cambio.");
        if (![data writeToFile:path options:NSDataWritingAtomic error:&error])
            return TPError(error);
        return @{ @"ok": @YES, @"backup": backup };
    }
}

+ (NSDictionary *)createFolderAtPath:(NSString *)raw {
    NSString *path = TPPath(raw);
    @synchronized(self) {
        if (!TPCovers(path) || !TPNoLinks(path)) return TPErr(@"Ruta no admitida.");
        NSDictionary *g = [self grant:path.stringByDeletingLastPathComponent];
        if (![g[@"ok"] boolValue]) return g;
        if (!TPNoLinkedComponents(path, YES)) return TPErr(@"Carpeta con ruta enlazada o inválida.");
        NSError *error = nil;
        if (![NSFileManager.defaultManager createDirectoryAtPath:path withIntermediateDirectories:NO attributes:nil error:&error])
            return TPError(error);
        return @{ @"ok": @YES };
    }
}

+ (NSDictionary *)deleteAtPath:(NSString *)raw {
    NSString *path = TPPath(raw);
    @synchronized(self) {
        if (!TPCovers(path) || !TPNoLinks(path) || !TPNoLinks(path.stringByDeletingLastPathComponent))
            return TPErr(@"Ruta no admitida o enlace simbólico.");
        if (TPIsProtectedRoot(path))
            return TPErr(@"No se puede borrar una carpeta raíz.");
        NSDictionary *g = [self grant:path.stringByDeletingLastPathComponent];
        if (![g[@"ok"] boolValue]) return g;
        g = [self grant:path];
        if (![g[@"ok"] boolValue]) return g;
        NSError *error = nil;
        NSString *backup = [self backupPathFor:path error:&error];
        if (!backup) return TPError(error);
        if (!TPNoLinkedComponents(path, NO)) return TPErr(@"Ruta enlazada: no se eliminó nada.");
        if (![NSFileManager.defaultManager removeItemAtPath:path error:&error]) return TPError(error);
        return @{ @"ok": @YES, @"backup": backup };
    }
}

+ (NSDictionary *)renameAtPath:(NSString *)raw toName:(NSString *)name {
    NSString *path = TPPath(raw);
    if (!name.length || [name containsString:@"/"] || [name isEqualToString:@"."] || [name isEqualToString:@".."])
        return TPErr(@"Nombre inválido.");
    NSString *destination = [path.stringByDeletingLastPathComponent stringByAppendingPathComponent:name];
    @synchronized(self) {
        if (!TPCovers(path) || !TPCovers(destination) ||
            TPIsProtectedRoot(path) || !TPNoLinks(path))
            return TPErr(@"Ruta no admitida.");
        NSDictionary *g = [self grant:path.stringByDeletingLastPathComponent];
        if (![g[@"ok"] boolValue]) return g;
        if ([NSFileManager.defaultManager fileExistsAtPath:destination]) return TPErr(@"Ya existe un archivo con ese nombre.");
        if (!TPNoLinkedComponents(path, NO) || !TPNoLinkedComponents(destination, YES))
            return TPErr(@"No se renombró: ruta enlazada o inválida.");
        NSError *error = nil;
        if (![NSFileManager.defaultManager moveItemAtPath:path toPath:destination error:&error]) return TPError(error);
        return @{ @"ok": @YES, @"path": destination };
    }
}

+ (NSDictionary *)copyFromPath:(NSString *)rawSrc toPath:(NSString *)rawDst {
    NSString *src = TPPath(rawSrc), *dst = TPPath(rawDst);
    @synchronized(self) {
        if (!TPCovers(src) || !TPCovers(dst) || !TPNoLinks(src)) return TPErr(@"Ruta no admitida.");
        NSDictionary *readGrant = [self grant:src];
        if (![readGrant[@"ok"] boolValue]) return readGrant;
        NSDictionary *writeGrant = [self grant:dst.stringByDeletingLastPathComponent];
        if (![writeGrant[@"ok"] boolValue]) return writeGrant;
        if ([NSFileManager.defaultManager fileExistsAtPath:dst]) return TPErr(@"El destino ya existe.");
        if (!TPNoLinkedComponents(src, NO) || !TPNoLinkedComponents(dst, YES))
            return TPErr(@"No se copió: ruta enlazada o inválida.");
        NSError *error = nil;
        if (![NSFileManager.defaultManager copyItemAtPath:src toPath:dst error:&error]) return TPError(error);
        return @{ @"ok": @YES, @"path": dst };
    }
}

+ (NSDictionary *)copyImportedFileFromURL:(NSURL *)sourceURL toPath:(NSString *)rawDst {
    NSString *dst = TPPath(rawDst);
    @synchronized(self) {
        if (!sourceURL.isFileURL || !TPCovers(dst) || !TPNoLinks(dst))
            return TPErr(@"Archivo o ruta de destino no admitidos.");
        NSString *parent = dst.stringByDeletingLastPathComponent;
        if (!TPNoLinks(parent)) return TPErr(@"El destino incluye un enlace simbólico.");
        NSDictionary *grant = [self grant:parent];
        if (![grant[@"ok"] boolValue]) return grant;
        if ([NSFileManager.defaultManager fileExistsAtPath:dst])
            return TPErr(@"El archivo ya existe. No se sobrescribió.");
        if (!TPNoLinkedComponents(dst, YES))
            return TPErr(@"No se importó: ruta enlazada o inválida.");
        NSError *error = nil;
        BOOL copied = [NSFileManager.defaultManager copyItemAtURL:sourceURL
                                toURL:[NSURL fileURLWithPath:dst] error:&error];
        if (!copied) return TPError(error);
        return @{ @"ok": @YES, @"path": dst };
    }
}

+ (NSDictionary *)moveFromPath:(NSString *)rawSrc toPath:(NSString *)rawDst {
    NSString *src = TPPath(rawSrc), *dst = TPPath(rawDst);
    @synchronized(self) {
        if (!TPCovers(src) || !TPCovers(dst) || !TPNoLinks(src) ||
            [dst isEqualToString:src] || [dst hasPrefix:[src stringByAppendingString:@"/"]])
            return TPErr(@"Rutas incompatibles para mover.");
        if (TPIsProtectedRoot(src))
            return TPErr(@"No se permite mover una raíz del explorador.");
        NSDictionary *srcGrant = [self grant:src];
        if (![srcGrant[@"ok"] boolValue]) return srcGrant;
        NSDictionary *dstGrant = [self grant:dst.stringByDeletingLastPathComponent];
        if (![dstGrant[@"ok"] boolValue]) return dstGrant;
        if ([NSFileManager.defaultManager fileExistsAtPath:dst])
            return TPErr(@"El destino ya existe, no se sobrescribió.");
        if (!TPNoLinkedComponents(src, NO) || !TPNoLinkedComponents(dst, YES))
            return TPErr(@"No se movió: ruta enlazada o inválida.");
        NSError *error = nil;
        if (![NSFileManager.defaultManager moveItemAtPath:src toPath:dst error:&error])
            return TPError(error);
        return @{ @"ok": @YES, @"path": dst };
    }
}

+ (NSDictionary *)exportToTemporaryFromPath:(NSString *)raw {
    NSString *src = TPPath(raw);
    @synchronized(self) {
        NSDictionary *g = [self grant:src];
        if (![g[@"ok"] boolValue]) return g;
        NSString *folder = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"TakopiShare-%@", NSUUID.UUID.UUIDString]];
        NSError *error = nil;
        if (![NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:&error])
            return TPError(error);
        NSString *dest = [folder stringByAppendingPathComponent:src.lastPathComponent];
        if (![NSFileManager.defaultManager copyItemAtPath:src toPath:dest error:&error])
            return TPError(error);
        return @{ @"ok": @YES, @"path": dest };
    }
}
@end
