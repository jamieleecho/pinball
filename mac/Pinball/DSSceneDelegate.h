//
//  DSSceneDelegate.h
//  Lost World Pinball
//
//  The UIScene life cycle the SDK now insists on.  UIKit builds the window
//  and the storyboard's initial view controller itself from the scene
//  manifest in Pinball-Info.plist; this class only exists to be told when the
//  window scene connects, so the Catalyst window can be shaped.
//

#import <UIKit/UIKit.h>

@interface DSSceneDelegate : UIResponder <UIWindowSceneDelegate>

@property (nonatomic, nullable) UIWindow *window;

@end
