//
//  DSSceneDelegate.m
//  Lost World Pinball
//

#import "DSSceneDelegate.h"

@implementation DSSceneDelegate

- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)connectionOptions {
    // Under the scene life cycle the window scene does not exist yet when
    // application:didFinishLaunchingWithOptions: runs, so the Catalyst
    // window setup that used to live there happens here instead.
#if TARGET_OS_MACCATALYST
    if ([scene isKindOfClass:UIWindowScene.class]) {
        UIWindowScene *windowScene = (UIWindowScene *)scene;
        windowScene.sizeRestrictions.minimumSize = CGSizeMake(320, 200);
        windowScene.titlebar.titleVisibility = UITitlebarTitleVisibilityHidden;
    }
#endif
}

@end
