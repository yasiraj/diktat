#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Swift can't catch Objective-C exceptions, and AVAudioEngine reports ordinary conditions (a microphone that
/// changed under it, a second tap) by raising them, which aborts the app. This turns them into Swift errors.
@interface DKTExceptionCatcher : NSObject
/// Runs `block`. An NSException raised inside it is returned as an error in the "DiktatException" domain.
+ (BOOL)run:(NS_NOESCAPE void (^)(void))block error:(NSError * _Nullable * _Nullable)error;
@end

NS_ASSUME_NONNULL_END
