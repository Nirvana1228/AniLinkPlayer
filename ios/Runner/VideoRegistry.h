#import <Flutter/Flutter.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^VideoFrameHandler)(NSObject<FlutterTexture> *texture);

@interface VideoRegistry : NSObject <FlutterPluginRegistry>
- (instancetype)initWithRegistry:(NSObject<FlutterPluginRegistry> *)registry
                   frameHandler:(VideoFrameHandler)frameHandler;
@end

NS_ASSUME_NONNULL_END
