// Takopi sandbox experiment: Objective-C bridge for GPL-3.0-or-later
// worse_query (Taj C) and hotd0g (Simon Münch). Do not distribute the
// combined build without complying with the third-party GPL licenses.
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
@interface TakopiSandboxBridge : NSObject
+ (NSDictionary<NSString *, id> *)statusForPath:(NSString *)path;
+ (NSDictionary<NSString *, id> *)listAtPath:(NSString *)path;
+ (NSDictionary<NSString *, id> *)readTextAtPath:(NSString *)path;
+ (NSDictionary<NSString *, id> *)infoAtPath:(NSString *)path;
+ (NSDictionary<NSString *, id> *)readHexAtPath:(NSString *)path offsetText:(NSString *)offsetText;
+ (NSDictionary<NSString *, id> *)readPlistAtPath:(NSString *)path NS_SWIFT_NAME(readPlist(atPath:));
+ (NSDictionary<NSString *, id> *)writeText:(NSString *)text toPath:(NSString *)path;
+ (NSDictionary<NSString *, id> *)createFolderAtPath:(NSString *)path;
+ (NSDictionary<NSString *, id> *)deleteAtPath:(NSString *)path;
+ (NSDictionary<NSString *, id> *)renameAtPath:(NSString *)path toName:(NSString *)name;
+ (NSDictionary<NSString *, id> *)copyFromPath:(NSString *)src toPath:(NSString *)dst;
+ (NSDictionary<NSString *, id> *)moveFromPath:(NSString *)src toPath:(NSString *)dst;
+ (NSDictionary<NSString *, id> *)copyImportedFileFromURL:(NSURL *)sourceURL toPath:(NSString *)dst NS_SWIFT_NAME(copyImportedFile(from:toPath:));
+ (NSDictionary<NSString *, id> *)exportToTemporaryFromPath:(NSString *)src;
+ (void)setDedicatedAppGroup:(NSString *)group;
+ (NSString *)dedicatedAppGroup;
@end
NS_ASSUME_NONNULL_END
