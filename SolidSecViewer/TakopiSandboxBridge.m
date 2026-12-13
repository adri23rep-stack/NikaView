// Experimental GPL-3.0 integration adapter for original PoCs.
// Original authors: Taj C (forcequitOS/worse_query) and Simon Münch (lostfnm/hotd0g).
// All file mutations are initiated by the person using Takopi.
#import "TakopiSandboxBridge.h"
#import "worse_query.h"
#import "Hotd0gShim.h"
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
    if (TPListable(path) || (TPReadable(path) && ![[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:NULL]))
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
            NSNumber *directory = nil, *symbolic = nil;
            [url getResourceValue:&directory forKey:NSURLIsDirectoryKey error:nil];
            [url getResourceValue:&symbolic forKey:NSURLIsSymbolicLinkKey error:nil];
            [items addObject:@{ @"name": url.lastPathComponent,
                                @"path": url.path,
                                @"isDirectory": directory ?: @NO,
                                @"isSymbolicLink": symbolic ?: @NO }];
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
        if ([attr fileSize] > 1024 * 1024)
            return TPErr(@"El editor de texto está limitado a archivos de 1 MB. Usa la opción de copia para archivos grandes.");
        NSData *data = [NSData dataWithContentsOfFile:path options:0 error:&error];
        if (!data) return TPError(error);
        NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        if (!text) return TPErr(@"Archivo binario; no se puede editar como UTF-8.");
        return @{ @"ok": @YES, @"text": text, @"method": g[@"method"] ?: @"iOS" };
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
        // Never delete one of the supported base directories.
        if ([path isEqualToString:@"/private/var/mobile/Containers"] ||
            [path isEqualToString:@"/private/var/mobile/Media"] ||
            [path isEqualToString:@"/private/var/mobile/Library"])
            return TPErr(@"No se puede borrar una carpeta raíz.");
        NSDictionary *g = [self grant:path.stringByDeletingLastPathComponent];
        if (![g[@"ok"] boolValue]) return g;
        g = [self grant:path];
        if (![g[@"ok"] boolValue]) return g;
        NSError *error = nil;
        NSString *backup = [self backupPathFor:path error:&error];
        if (!backup) return TPError(error);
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
        if (!TPCovers(path) || !TPCovers(destination) || !TPNoLinks(path)) return TPErr(@"Ruta no admitida.");
        NSDictionary *g = [self grant:path.stringByDeletingLastPathComponent];
        if (![g[@"ok"] boolValue]) return g;
        if ([NSFileManager.defaultManager fileExistsAtPath:destination]) return TPErr(@"Ya existe un archivo con ese nombre.");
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
        NSError *error = nil;
        if (![NSFileManager.defaultManager copyItemAtPath:src toPath:dst error:&error]) return TPError(error);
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
