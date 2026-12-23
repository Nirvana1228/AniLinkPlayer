#import "VideoRegistry.h"

// Observe only media_kit's texture notifications. Keep ownership and texture
// IDs with Flutter, and use the same decoded frames for PiP (including libass).
@interface VideoTextures : NSObject <FlutterTextureRegistry>
@property(nonatomic, strong) NSObject<FlutterTextureRegistry> *target;
@property(nonatomic, copy) VideoFrameHandler frameHandler;
@property(nonatomic, strong) NSMapTable<NSNumber *, NSObject<FlutterTexture> *> *textures;
@end

@implementation VideoTextures
- (int64_t)registerTexture:(NSObject<FlutterTexture> *)texture {
  int64_t key = [self.target registerTexture:texture];
  [self.textures setObject:texture forKey:@(key)];
  return key;
}

- (void)textureFrameAvailable:(int64_t)key {
  [self.target textureFrameAvailable:key];
  NSObject<FlutterTexture> *texture = [self.textures objectForKey:@(key)];
  if (texture) self.frameHandler(texture);
}

- (void)unregisterTexture:(int64_t)key {
  [self.textures removeObjectForKey:@(key)];
  [self.target unregisterTexture:key];
}
@end

// Forward all registrar operations other than textures to the engine.
@interface VideoRegistrar : NSObject
@property(nonatomic, strong) NSObject<FlutterPluginRegistrar> *target;
@property(nonatomic, strong) VideoTextures *textures;
@end

@implementation VideoRegistrar
- (id)forwardingTargetForSelector:(SEL)selector {
  return self.target;
}
- (BOOL)respondsToSelector:(SEL)selector {
  return [super respondsToSelector:selector] || [self.target respondsToSelector:selector];
}
- (BOOL)conformsToProtocol:(Protocol *)protocol {
  return [super conformsToProtocol:protocol] || [self.target conformsToProtocol:protocol];
}
@end

@implementation VideoRegistry {
  NSObject<FlutterPluginRegistry> *_registry;
  VideoFrameHandler _frameHandler;
}

- (instancetype)initWithRegistry:(NSObject<FlutterPluginRegistry> *)registry
                   frameHandler:(VideoFrameHandler)frameHandler {
  if ((self = [super init])) {
    _registry = registry;
    _frameHandler = [frameHandler copy];
  }
  return self;
}

- (NSObject<FlutterPluginRegistrar> *)registrarForPlugin:(NSString *)key {
  NSObject<FlutterPluginRegistrar> *target = [_registry registrarForPlugin:key];
  if (!target || ![key isEqualToString:@"MediaKitVideoPlugin"]) return target;
  VideoRegistrar *registrar = [VideoRegistrar new];
  registrar.target = target;
  registrar.textures = [VideoTextures new];
  registrar.textures.target = target.textures;
  registrar.textures.textures = [NSMapTable strongToWeakObjectsMapTable];
  registrar.textures.frameHandler = _frameHandler;
  return (NSObject<FlutterPluginRegistrar> *)registrar;
}

- (BOOL)hasPlugin:(NSString *)key { return [_registry hasPlugin:key]; }
- (NSObject *)valuePublishedByPlugin:(NSString *)key { return [_registry valuePublishedByPlugin:key]; }
@end
