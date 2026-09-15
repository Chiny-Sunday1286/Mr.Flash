#include <Foundation/Foundation.h>
#import <objc/objc.h>
#import <UIKit/UIColor+Private.h>
#import "TLRootViewController.h"
#import "TLConstants.h"
#import "TLFlashCapability.h"

/**
 * TLRootViewController
 *
 * Main view controller for TrollLEDs application.
 * Manages LED control sliders and settings for both legacy and modern devices.
 */

@interface TLRootViewController () {
    BOOL locked;
    double LEDLevel;
    int WarmLEDPercentile;
    int CoolLED0Level;
    int CoolLED1Level;
    int WarmLED0Level;
    int WarmLED1Level;
    int CenterLEDLevel;
    int CornerLEDLevel;
    int SideLEDLevel;
    BOOL constraintsCreated;          // Performance: Cache flag to avoid recreating constraints
    CGSize lastViewSize;              // Performance: Track view size changes for layout optimization
    UIEdgeInsets lastSafeAreaInsets;  // Rebuild when the home indicator or status bar inset changes
}

@property(nonatomic, strong) NSMutableArray<UISlider *> *sliders;
@property(nonatomic, strong) NSMutableArray<NSLayoutConstraint *> *sliderConstraints;
@property(nonatomic, strong) NSMutableArray<UILabel *> *sliderLabels;
@property(nonatomic, strong) NSMutableArray<NSLayoutConstraint *> *sliderLabelConstraints;
@property(nonatomic, strong) NSMutableArray<UILabel *> *sliderValueLabels;
@property(nonatomic, strong) NSMutableArray<NSLayoutConstraint *> *sliderValueLabelConstraints;
@property(nonatomic, strong) UISwitch *lockSwitch;
@property(nonatomic, strong) NSMutableArray<NSLayoutConstraint *> *lockSwitchConstraints;
@property(nonatomic, strong) UILabel *lockSwitchLabel;
@property(nonatomic, strong) NSMutableArray<NSLayoutConstraint *> *lockSwitchLabelConstraints;
@property(nonatomic, strong) UISegmentedControl *ledCount;
@property(nonatomic, strong) NSMutableArray<NSLayoutConstraint *> *ledCountConstraints;
@property(nonatomic, strong) UILabel *ledCountLabel;
@property(nonatomic, strong) NSMutableArray<NSLayoutConstraint *> *ledCountLabelConstraints;

// Modern grayscale skin: elevated cards + thin display type
@property(nonatomic, strong) UIView *topCard;
@property(nonatomic, strong) UIView *sliderCard;
@property(nonatomic, strong) UIView *bottomCard;
@property(nonatomic, strong) UILabel *titleLabel;
@property(nonatomic, strong) UILabel *subtitleLabel;
@property(nonatomic, strong) NSMutableArray<NSLayoutConstraint *> *topCardConstraints;
@property(nonatomic, strong) NSMutableArray<NSLayoutConstraint *> *sliderCardConstraints;
@property(nonatomic, strong) NSMutableArray<NSLayoutConstraint *> *bottomCardConstraints;
@end

@implementation TLRootViewController

@synthesize deviceManager = _deviceManager;
@synthesize shortcutAction = _shortcutAction;
@synthesize sliders = _sliders;
@synthesize sliderConstraints = _sliderConstraints;
@synthesize sliderLabels = _sliderLabels;
@synthesize sliderLabelConstraints = _sliderLabelConstraints;
@synthesize sliderValueLabels = _sliderValueLabels;
@synthesize sliderValueLabelConstraints = _sliderValueLabelConstraints;
@synthesize lockSwitch = _lockSwitch;
@synthesize lockSwitchConstraints = _lockSwitchConstraints;
@synthesize lockSwitchLabel = _lockSwitchLabel;
@synthesize lockSwitchLabelConstraints = _lockSwitchLabelConstraints;
@synthesize ledCount = _ledCount;
@synthesize ledCountConstraints = _ledCountConstraints;

- (instancetype)init {
    self = [super init];
    if (self) {
        [self initDeviceManager];
    }
    return self;
}

- (void)initDeviceManager {
    _deviceManager = [[TLDeviceManager alloc] init];
    [_deviceManager initVendor];

    // Check if vendor initialization failed
    if (_deviceManager.currentError) {
        return; // Error will be displayed in viewDidLoad
    }

    [_deviceManager checkType];
    [self updateHomeScreenShortcuts];

    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if (![defaults objectForKey:kTLQuadLEDsKey]) {
        NSString *productType = TLCopyProductType();
        [defaults setBool:TLProductPrefersQuadPhysicalLEDs(productType) forKey:kTLQuadLEDsKey];
    }

    // Setup stream and refine API from TorchManualParameters on the flashlight stream (authoritative for this app).
    BOOL success = [_deviceManager setupStream];
    if (!success) {
        NSLog(@"TrollLEDs: Initial stream setup failed: %@", _deviceManager.currentError);
        return;
    }

    if (_deviceManager.currentError) {
        return;
    }
}

- (void)setupStream {
    BOOL success = [_deviceManager setupStream];
    if (!success && _deviceManager.currentError) {
        // If setup fails, display error to user
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"LED Control Error"
                                                                       message:_deviceManager.currentError
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];

        // Also post accessibility notification
        UIAccessibilityPostNotification(
            UIAccessibilityAnnouncementNotification,
            [NSString stringWithFormat:@"LED Control Error: %@", _deviceManager.currentError]);
    }
}

- (void)releaseStream {
    @try {
        [_deviceManager releaseStream];
    } @catch (NSException *exception) {
        NSLog(@"TrollLEDs: Exception while releasing stream: %@", exception.reason);
        // Post accessibility notification about the error
        UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification,
                                        @"Warning: Error while releasing LED control");
    }
}

- (BOOL)isQuadLEDs {
    return [[NSUserDefaults standardUserDefaults] boolForKey:kTLQuadLEDsKey];
}

- (BOOL)showsPhysicalLEDCount {
    return ![_deviceManager isLegacyLEDs] && ![_deviceManager isSegmentedLEDs];
}

#pragma mark - State Persistence

/**
 * Saves the current LED levels and lock state to UserDefaults.
 * This allows the app to restore the previous state on next launch.
 */
- (void)saveState {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];

    // Save lock state
    [defaults setBool:locked forKey:kTLLockStateKey];

    // Save LED levels based on device type
    if ([_deviceManager isLegacyLEDs]) {
        [defaults setDouble:LEDLevel forKey:kTLTorchLevelKey];
        [defaults setInteger:WarmLEDPercentile forKey:kTLWarmthPercentileKey];
    } else if ([_deviceManager isSegmentedLEDs]) {
        [defaults setInteger:CenterLEDLevel forKey:kTLCenterLEDLevelKey];
        [defaults setInteger:CornerLEDLevel forKey:kTLCornerLEDLevelKey];
        [defaults setInteger:SideLEDLevel forKey:kTLSideLEDLevelKey];
    } else {
        [defaults setInteger:CoolLED0Level forKey:kTLCoolLED0LevelKey];
        [defaults setInteger:CoolLED1Level forKey:kTLCoolLED1LevelKey];
        [defaults setInteger:WarmLED0Level forKey:kTLWarmLED0LevelKey];
        [defaults setInteger:WarmLED1Level forKey:kTLWarmLED1LevelKey];
    }

    [defaults synchronize];
}

/**
 * Restores the previously saved LED levels and lock state from UserDefaults.
 * Called during initialization to restore the last known state.
 */
- (void)restoreState {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];

    // Restore lock state (default to YES if not set)
    if ([defaults objectForKey:kTLLockStateKey]) {
        locked = [defaults boolForKey:kTLLockStateKey];
    } else {
        locked = YES; // Default state
    }

    // Restore LED levels based on device type
    if ([_deviceManager isLegacyLEDs]) {
        if ([defaults objectForKey:kTLTorchLevelKey]) {
            LEDLevel = [defaults doubleForKey:kTLTorchLevelKey];
        }
        if ([defaults objectForKey:kTLWarmthPercentileKey]) {
            WarmLEDPercentile = [defaults integerForKey:kTLWarmthPercentileKey];
        }
    } else if ([_deviceManager isSegmentedLEDs]) {
        if ([defaults objectForKey:kTLCenterLEDLevelKey])
            CenterLEDLevel = (int)[defaults integerForKey:kTLCenterLEDLevelKey];
        if ([defaults objectForKey:kTLCornerLEDLevelKey])
            CornerLEDLevel = (int)[defaults integerForKey:kTLCornerLEDLevelKey];
        if ([defaults objectForKey:kTLSideLEDLevelKey])
            SideLEDLevel = (int)[defaults integerForKey:kTLSideLEDLevelKey];
    } else {
        if ([defaults objectForKey:kTLCoolLED0LevelKey]) {
            CoolLED0Level = (int)[defaults integerForKey:kTLCoolLED0LevelKey];
        }
        if ([defaults objectForKey:kTLCoolLED1LevelKey]) {
            CoolLED1Level = (int)[defaults integerForKey:kTLCoolLED1LevelKey];
        }
        if ([defaults objectForKey:kTLWarmLED0LevelKey]) {
            WarmLED0Level = (int)[defaults integerForKey:kTLWarmLED0LevelKey];
        }
        if ([defaults objectForKey:kTLWarmLED1LevelKey]) {
            WarmLED1Level = (int)[defaults integerForKey:kTLWarmLED1LevelKey];
        }
    }
}

/**
 * Applies the restored state to the UI sliders.
 * Should be called after UI elements are created.
 */
- (void)applyRestoredStateToUI {
    if (!_sliders || _sliders.count == 0)
        return;

    if ([_deviceManager isLegacyLEDs]) {
        if (_sliders.count > 0)
            _sliders[0].value = LEDLevel;
        if (_sliders.count > 1)
            _sliders[1].value = WarmLEDPercentile;
    } else if ([_deviceManager isSegmentedLEDs]) {
        if (_sliders.count > 0)
            _sliders[0].value = CenterLEDLevel;
        if (_sliders.count > 1)
            _sliders[1].value = CornerLEDLevel;
        if (_sliders.count > 2)
            _sliders[2].value = SideLEDLevel;
    } else {
        if (_sliders.count > 0)
            _sliders[0].value = CoolLED0Level;
        if (_sliders.count > 1)
            _sliders[1].value = CoolLED1Level;
        if (_sliders.count > 2)
            _sliders[2].value = WarmLED0Level;
        if (_sliders.count > 3)
            _sliders[3].value = WarmLED1Level;
    }

    // Update value labels
    for (int i = 0; i < _sliders.count; i++) {
        [self updateSliderValueLabel:i withValue:(int)_sliders[i].value];
    }

    // Apply to hardware if locked
    if (locked) {
        [self updateParameters];
    }
}

#pragma mark - Shortcut Handling

- (void)updateHomeScreenShortcuts {
    UIApplicationShortcutIcon *icon =
        [UIApplicationShortcutIcon iconWithType:UIApplicationShortcutIconTypeCapturePhoto];
    BOOL segmented = [_deviceManager isSegmentedLEDs];
    UIApplicationShortcutItem *first;
    UIApplicationShortcutItem *second;
    if (segmented) {
        first = [[UIApplicationShortcutItem alloc] initWithType:kTLShortcutCenterOn
                                               localizedTitle:@"Center On"
                                            localizedSubtitle:nil
                                                         icon:icon
                                                     userInfo:nil];
        second = [[UIApplicationShortcutItem alloc] initWithType:kTLShortcutRingOn
                                                localizedTitle:@"Ring On"
                                             localizedSubtitle:nil
                                                          icon:icon
                                                      userInfo:nil];
    } else {
        first = [[UIApplicationShortcutItem alloc] initWithType:kTLShortcutWhiteOn
                                               localizedTitle:@"White On"
                                            localizedSubtitle:nil
                                                         icon:icon
                                                     userInfo:nil];
        second = [[UIApplicationShortcutItem alloc] initWithType:kTLShortcutAmberOn
                                                localizedTitle:@"Amber On"
                                             localizedSubtitle:nil
                                                          icon:icon
                                                      userInfo:nil];
    }
    UIApplicationShortcutItem *allOn =
        [[UIApplicationShortcutItem alloc] initWithType:kTLShortcutAllOn
                                       localizedTitle:@"All On"
                                    localizedSubtitle:nil
                                                 icon:icon
                                             userInfo:nil];
    [UIApplication sharedApplication].shortcutItems = @[ first, second, allOn ];
}

- (void)handleShortcutAction:(NSString *)shortcutType withParameters:(NSArray<NSURLQueryItem *> *)parameters {
    BOOL legacy = [_deviceManager isLegacyLEDs];
    BOOL segmented = [_deviceManager isSegmentedLEDs];
    BOOL quad = [self isQuadLEDs];
    if ([shortcutType isEqualToString:kTLShortcutAmberOn] && !segmented) {
        if (legacy) {
            LEDLevel = 100;
            WarmLEDPercentile = 100;
        } else {
            CoolLED0Level = 0;
            CoolLED1Level = 0;
            WarmLED0Level = kTLQuadLEDMaxLevel;
            WarmLED1Level = quad ? kTLQuadLEDMaxLevel : 0;
        }
    } else if ([shortcutType isEqualToString:kTLShortcutWhiteOn] && !segmented) {
        if (legacy) {
            LEDLevel = 100;
            WarmLEDPercentile = 0;
        } else {
            CoolLED0Level = kTLQuadLEDMaxLevel;
            CoolLED1Level = quad ? kTLQuadLEDMaxLevel : 0;
            WarmLED0Level = 0;
            WarmLED1Level = 0;
        }
    } else if ([shortcutType isEqualToString:kTLShortcutRingOn] && segmented) {
        CenterLEDLevel = 0;
        CornerLEDLevel = kTLQuadLEDMaxLevel;
        SideLEDLevel = kTLQuadLEDMaxLevel;
    } else if ([shortcutType isEqualToString:kTLShortcutCenterOn] && segmented) {
        CenterLEDLevel = kTLQuadLEDMaxLevel;
        CornerLEDLevel = 0;
        SideLEDLevel = 0;
    } else if ([shortcutType isEqualToString:kTLShortcutAllOn]) {
        if (legacy) {
            LEDLevel = 100;
        } else if (segmented) {
            CenterLEDLevel = kTLQuadLEDMaxLevel;
            CornerLEDLevel = kTLQuadLEDMaxLevel;
            SideLEDLevel = kTLQuadLEDMaxLevel;
        } else {
            CoolLED0Level = kTLQuadLEDMaxLevel;
            CoolLED1Level = quad ? kTLQuadLEDMaxLevel : 0;
            WarmLED0Level = kTLQuadLEDMaxLevel;
            WarmLED1Level = quad ? kTLQuadLEDMaxLevel : 0;
        }
    } else if ([shortcutType isEqualToString:kTLShortcutAllOff]) {
        if (legacy) {
            LEDLevel = 0;
        } else if (segmented) {
            CenterLEDLevel = 0;
            CornerLEDLevel = 0;
            SideLEDLevel = 0;
        } else {
            CoolLED0Level = 0;
            CoolLED1Level = 0;
            WarmLED0Level = 0;
            WarmLED1Level = 0;
        }
    } else if ([shortcutType isEqualToString:kTLShortcutManual]) {
        if (segmented) {
            for (NSURLQueryItem *parameter in parameters) {
                if ([parameter.name isEqualToString:@"centerLED"])
                    CenterLEDLevel = [parameter.value intValue];
                else if ([parameter.name isEqualToString:@"cornerLED"])
                    CornerLEDLevel = [parameter.value intValue];
                else if ([parameter.name isEqualToString:@"sideLED"])
                    SideLEDLevel = [parameter.value intValue];
            }
        } else if (!legacy) {
            for (NSURLQueryItem *parameter in parameters) {
                if ([parameter.name isEqualToString:@"coolLED0"])
                    CoolLED0Level = [parameter.value intValue];
                else if ([parameter.name isEqualToString:@"coolLED1"])
                    CoolLED1Level = [parameter.value intValue];
                else if ([parameter.name isEqualToString:@"warmLED0"])
                    WarmLED0Level = [parameter.value intValue];
                else if ([parameter.name isEqualToString:@"warmLED1"])
                    WarmLED1Level = [parameter.value intValue];
            }
        }
    }
    if (legacy) {
        _sliders[0].value = LEDLevel;
        _sliders[1].value = WarmLEDPercentile;
    } else if (segmented) {
        _sliders[0].value = CenterLEDLevel;
        _sliders[1].value = CornerLEDLevel;
        _sliders[2].value = SideLEDLevel;
    } else {
        _sliders[0].value = CoolLED0Level;
        _sliders[1].value = CoolLED1Level;
        _sliders[2].value = WarmLED0Level;
        _sliders[3].value = WarmLED1Level;
    }
    for (int i = 0; i < _sliders.count; i++)
        [self updateSliderValueLabel:i withValue:_sliders[i].value];
    [self updateParameters];
}

- (void)printError:(NSString *)errorText {
    UILabel *error = [[UILabel alloc] init];
    error.translatesAutoresizingMaskIntoConstraints = NO;
    error.text = errorText;
    error.textColor = [UIColor systemRedColor];
    error.textAlignment = NSTextAlignmentCenter;
    error.numberOfLines = 2;

    // Accessibility support for error messages
    error.isAccessibilityElement = YES;
    error.accessibilityLabel = @"Error";
    error.accessibilityValue = errorText;
    error.accessibilityTraits = UIAccessibilityTraitStaticText;
    error.accessibilityIdentifier = @"errorLabel";

    [self.view addSubview:error];
    [NSLayoutConstraint activateConstraints:@[
        [error.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [error.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor],
        [error.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:20],
        [error.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-20]
    ]];

    // Post accessibility announcement for immediate feedback
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification,
                                    [NSString stringWithFormat:@"Error: %@", errorText]);
}

- (NSString *)labelText:(int)index {
    if ([_deviceManager isLegacyLEDs]) {
        switch (index) {
            case 0:
                return @"Torch Level";
            case 1:
                return @"Warmth";
        }
    } else if ([_deviceManager isSegmentedLEDs]) {
        switch (index) {
            case 0:
                return @"Center";
            case 1:
                return @"Corners";
            case 2:
                return @"Sides";
        }
    } else {
        switch (index) {
            case 0:
                return @"Cool LED 0";
            case 1:
                return @"Cool LED 1";
            case 2:
                return @"Warm LED 0";
            case 3:
                return @"Warm LED 1";
        }
    }
    return @"";
}

- (UIColor *)color:(int)index {
    // Grayscale ramp: luminance carries meaning now, not hue.
    if ([_deviceManager isSegmentedLEDs]) {
        switch (index) {
            case 1:
                return [UIColor colorWithWhite:0.72 alpha:1.0];
            case 2:
                return [UIColor colorWithWhite:0.5 alpha:1.0];
            default:
                return [UIColor colorWithWhite:0.92 alpha:1.0];
        }
    }
    BOOL isWarm = [_deviceManager isLegacyLEDs] ? index == 1 : (index == 2 || index == 3);
    return isWarm ? [UIColor colorWithWhite:0.6 alpha:1.0] : [UIColor colorWithWhite:0.92 alpha:1.0];
}

- (NSString *)switchLabel {
    return locked ? @"On: Only TrollLEDs can control the LEDs"
                  : @"Off: Release the LEDs to other apps (this may take few seconds)";
}

- (void)configureTableView {
    UITableView *tableView = (UITableView *)self.view;
    tableView.scrollEnabled = NO;
    tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    tableView.backgroundColor = [UIColor colorWithWhite:0.07 alpha:1.0];
}

#pragma mark - Design System (modern grayscale)

/** Elevated translucent card with continuous-curve corners, per the reference layout. */
- (UIView *)makeCard {
    UIView *card = [[UIView alloc] init];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.055];
    card.layer.cornerRadius = 28.0;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.layer.borderWidth = 1.0;
    card.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.08].CGColor;
    return card;
}

/** Small uppercase tracked caption, like the reference's section labels. */
- (UILabel *)makeCaption:(NSString *)text {
    UILabel *caption = [[UILabel alloc] init];
    caption.translatesAutoresizingMaskIntoConstraints = NO;
    NSDictionary *attrs = @{
        NSKernAttributeName : @(0.8),
    };
    caption.attributedText = [[NSAttributedString alloc] initWithString:[text uppercaseString] attributes:attrs];
    caption.font = [UIFont systemFontOfSize:11 weight:UIFontWeightSemibold];
    caption.textColor = [UIColor colorWithWhite:0.45 alpha:1.0];
    return caption;
}

- (void)configureLockSwitch {
    _topCardConstraints = [NSMutableArray new];
    _lockSwitchConstraints = [NSMutableArray new];
    _lockSwitchLabelConstraints = [NSMutableArray new];

    _topCard = [self makeCard];
    [self.view addSubview:_topCard];

    _titleLabel = [[UILabel alloc] init];
    _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _titleLabel.text = @"LED Flash";
    _titleLabel.font = [UIFont systemFontOfSize:34 weight:UIFontWeightThin];
    _titleLabel.textColor = [UIColor colorWithWhite:0.95 alpha:1.0];
    [_topCard addSubview:_titleLabel];

    _subtitleLabel = [self makeCaption:@"Manual Torch Control"];
    [_topCard addSubview:_subtitleLabel];

    _lockSwitch = [[UISwitch alloc] init];
    _lockSwitch.translatesAutoresizingMaskIntoConstraints = NO;
    [_lockSwitch addTarget:self action:@selector(lockStateChanged:) forControlEvents:UIControlEventValueChanged];
    _lockSwitch.onTintColor = [UIColor colorWithWhite:0.85 alpha:1.0];
    [_topCard addSubview:_lockSwitch];

    // Apply the restored lock state (restoreState runs before this method)
    _lockSwitch.isOn = locked;
    _lockSwitch.accessibilityValue = locked ? @"On" : @"Off";

    _lockSwitchLabel = [[UILabel alloc] init];
    _lockSwitchLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _lockSwitchLabel.text = [self switchLabel];
    _lockSwitchLabel.textAlignment = NSTextAlignmentLeft;
    _lockSwitchLabel.numberOfLines = 2;
    _lockSwitchLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightRegular];
    _lockSwitchLabel.textColor = [UIColor colorWithWhite:0.45 alpha:1.0];
    [_topCard addSubview:_lockSwitchLabel];

    _lockSwitch.accessibilityIdentifier = kTLAccessibilityLockSwitch;
}

- (void)configureLEDCount {
    _ledCountConstraints = [[NSMutableArray alloc] init];
    _ledCountLabelConstraints = [[NSMutableArray alloc] init];
    _bottomCardConstraints = [NSMutableArray new];

    _bottomCard = [self makeCard];
    [self.view addSubview:_bottomCard];

    _ledCount = [[UISegmentedControl alloc] initWithItems:@["Dual", @"Quad"]];
    _ledCount.translatesAutoresizingMaskIntoConstraints = NO;
    _ledCount.selectedSegmentIndex = [self isQuadLEDs] ? 1 : 0;
    [_ledCount addTarget:self action:@selector(ledCountChanged:) forControlEvents:UIControlEventValueChanged];

    // Accessibility support
    _ledCount.isAccessibilityElement = YES;
    _ledCount.accessibilityLabel = @"Physical LED Count";
    _ledCount.accessibilityHint =
        @"Select Dual for devices with two physical LEDs or Quad for devices with four physical LEDs";
    _ledCount.accessibilityIdentifier = @"ledCountSegmentedControl";

    [_bottomCard addSubview:_ledCount];

    _ledCountLabel = [self makeCaption:@"Physical LED Count"];
    _ledCountLabel.isAccessibilityElement = NO; // Label is descriptive, control is interactive

    [_bottomCard addSubview:_ledCountLabel];
}

/**
 * Rounded track image stretched along the slider. Height is the on-screen thickness
 * because the slider is rotated after the image is drawn.
 */
- (UIImage *)sliderTrackImageWithColor:(UIColor *)color {
    CGFloat thickness = kTLSliderTrackThickness;
    CGSize size = CGSizeMake(thickness + 2.0, thickness);
    UIGraphicsBeginImageContextWithOptions(size, NO, 0);
    UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, size.width, size.height)
                                                     cornerRadius:thickness / 2.0];
    [color setFill];
    [path fill];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return [image resizableImageWithCapInsets:UIEdgeInsetsMake(0, thickness / 2.0, 0, thickness / 2.0)
                                  resizingMode:UIImageResizingModeStretch];
}

/** Circular thumb larger than the track, with a soft shadow so it stays easy to see and grab. */
- (UIImage *)sliderThumbImageWithColor:(UIColor *)color {
    CGFloat diameter = kTLSliderThumbDiameter;
    CGFloat padding = (kTLSliderWidth - diameter) / 2.0;
    CGRect rect = CGRectMake(padding, padding, diameter, diameter);

    UIGraphicsBeginImageContextWithOptions(CGSizeMake(kTLSliderWidth, kTLSliderWidth), NO, 0);
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGContextSetShadowWithColor(context, CGSizeMake(0, 1.5), 3.0, [UIColor colorWithWhite:0 alpha:0.5].CGColor);

    UIBezierPath *thumb = [UIBezierPath bezierPathWithOvalInRect:rect];
    [color setFill];
    [thumb fill];

    CGContextSetShadowWithColor(context, CGSizeZero, 0, NULL);
    [[UIColor colorWithWhite:0 alpha:0.22] setStroke];
    thumb.lineWidth = 1.0;
    [thumb stroke];

    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

- (void)applyAppearanceToSlider:(UISlider *)slider color:(UIColor *)color {
    UIImage *thumb = [self sliderThumbImageWithColor:color];
    [slider setThumbImage:thumb forState:UIControlStateNormal];
    [slider setThumbImage:thumb forState:UIControlStateHighlighted];

    UIImage *filledTrack = [self sliderTrackImageWithColor:color];
    UIImage *emptyTrack = [self sliderTrackImageWithColor:[color colorWithAlphaComponent:0.3]];
    [slider setMinimumTrackImage:filledTrack forState:UIControlStateNormal];
    [slider setMinimumTrackImage:filledTrack forState:UIControlStateHighlighted];
    [slider setMaximumTrackImage:emptyTrack forState:UIControlStateNormal];
    [slider setMaximumTrackImage:emptyTrack forState:UIControlStateHighlighted];
}

- (void)configureLEDSliders:(int)sliderCount maximumValue:(int)maximumValue {
    _sliders = [[NSMutableArray alloc] init];
    _sliderConstraints = [[NSMutableArray alloc] init];
    _sliderLabels = [[NSMutableArray alloc] init];
    _sliderLabelConstraints = [[NSMutableArray alloc] init];
    _sliderValueLabels = [[NSMutableArray alloc] init];
    _sliderValueLabelConstraints = [[NSMutableArray alloc] init];

    // The sliders live on their own elevated card, added first so everything else draws on top.
    _sliderCard = [self makeCard];
    [self.view addSubview:_sliderCard];
    _sliderCardConstraints = [NSMutableArray new];

    for (NSInteger i = 0; i < sliderCount; i++) {
        UIColor *color = [self color:i];

        UISlider *slider = [[UISlider alloc] init];
        slider.translatesAutoresizingMaskIntoConstraints = NO;
        slider.minimumValue = 0;
        slider.maximumValue = maximumValue;
        slider.value = 0;
        [self applyAppearanceToSlider:slider color:color];
        slider.transform = CGAffineTransformMakeRotation(-M_PI_2);
        slider.tag = i;
        [slider addTarget:self action:@selector(sliderValueChanged:) forControlEvents:UIControlEventValueChanged];

        // Accessibility support
        slider.isAccessibilityElement = YES;
        slider.accessibilityLabel = [self labelText:i];
        slider.accessibilityHint = @"Adjust LED brightness level. Double tap and hold to adjust the value.";
        slider.accessibilityIdentifier = [NSString stringWithFormat:@"ledSlider%ld", (long)i];

        [self.view addSubview:slider];
        [_sliders addObject:slider];

        UILabel *label = [[UILabel alloc] init];
        label.translatesAutoresizingMaskIntoConstraints = NO;
        label.text = [[self labelText:i] uppercaseString];
        label.textColor = [UIColor colorWithWhite:0.62 alpha:1.0];
        label.textAlignment = NSTextAlignmentCenter;
        label.font = [UIFont systemFontOfSize:11 weight:UIFontWeightSemibold];
        label.adjustsFontSizeToFitWidth = YES;
        label.minimumScaleFactor = 0.75;
        label.tag = i;

        // Accessibility support
        label.isAccessibilityElement = YES;
        label.accessibilityLabel = [NSString stringWithFormat:@"%@ label", [self labelText:i]];
        label.accessibilityHint = @"Tap to toggle this LED on or off";
        label.accessibilityTraits = UIAccessibilityTraitButton;
        label.accessibilityIdentifier = [NSString stringWithFormat:@"ledLabel%ld", (long)i];

        UITapGestureRecognizer *labelTap =
            [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(sliderValueTapped:)];
        labelTap.numberOfTapsRequired = 1;
        label.userInteractionEnabled = YES;
        [label addGestureRecognizer:labelTap];

        [self.view addSubview:label];
        [_sliderLabels addObject:label];

        UILabel *valueLabel = [[UILabel alloc] init];
        valueLabel.translatesAutoresizingMaskIntoConstraints = NO;
        valueLabel.text = @"0";
        valueLabel.textColor = [UIColor colorWithWhite:0.95 alpha:1.0];
        valueLabel.textAlignment = NSTextAlignmentCenter;
        valueLabel.font = [UIFont monospacedDigitSystemFontOfSize:34 weight:UIFontWeightThin];
        valueLabel.tag = i;

        // Accessibility support
        valueLabel.isAccessibilityElement = YES;
        valueLabel.accessibilityLabel = [NSString stringWithFormat:@"%@ value", [self labelText:i]];
        valueLabel.accessibilityHint = @"Current LED brightness value. Tap to toggle this LED on or off";
        valueLabel.accessibilityTraits = UIAccessibilityTraitButton | UIAccessibilityTraitUpdatesFrequently;
        valueLabel.accessibilityIdentifier = [NSString stringWithFormat:@"ledValue%ld", (long)i];

        UITapGestureRecognizer *valueLabelTap =
            [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(sliderValueTapped:)];
        valueLabelTap.numberOfTapsRequired = 1;
        valueLabel.userInteractionEnabled = YES;
        [valueLabel addGestureRecognizer:valueLabelTap];

        [self.view addSubview:valueLabel];
        [_sliderValueLabels addObject:valueLabel];
    }
}

- (void)viewDidLoad {
    [super viewDidLoad];

    [self configureTableView];

    NSString *currentError = _deviceManager.currentError;
    if (currentError) {
        [self printError:currentError];
        return;
    }

    BOOL isLegacyLEDs = [_deviceManager isLegacyLEDs];
    int sliderCount = kTLQuadSliderCount;
    int maxValue = kTLQuadLEDMaxLevel;
    if (isLegacyLEDs) {
        sliderCount = kTLLegacySliderCount;
        maxValue = kTLLegacyLEDMaxLevel;
    } else if ([_deviceManager isSegmentedLEDs]) {
        sliderCount = kTLSegmentedSliderCount;
    }

    // Restore state before configuring UI
    [self restoreState];

    [self configureLockSwitch];
    if ([self showsPhysicalLEDCount])
        [self configureLEDCount];
    [self configureLEDSliders:sliderCount maximumValue:maxValue];

    // Apply restored state to UI elements
    [self applyRestoredStateToUI];

    if (_shortcutAction) {
        [self handleShortcutAction:_shortcutAction withParameters:nil];
        _shortcutAction = nil;
    }
}

/**
 * Layout pass for view. Recreates constraints only when the view size or safe area changes.
 */
- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];

    NSString *currentError = _deviceManager.currentError;
    if (currentError)
        return;

    UIEdgeInsets safeInsets = UIEdgeInsetsZero;
    if (@available(iOS 11.0, *))
        safeInsets = self.view.safeAreaInsets;

    // Only recreate constraints when the size or safe area changes.
    if (constraintsCreated && CGSizeEqualToSize(lastViewSize, self.view.bounds.size) &&
        UIEdgeInsetsEqualToEdgeInsets(lastSafeAreaInsets, safeInsets)) {
        return;
    }

    lastViewSize = self.view.bounds.size;
    lastSafeAreaInsets = safeInsets;
    BOOL showsLEDCount = [self showsPhysicalLEDCount];

    // Deactivate and clear existing constraints
    [self deactivateAllConstraints:!showsLEDCount];

    // Setup constraints for each UI element
    [self setupLockSwitchConstraints];
    if (showsLEDCount) {
        [self setupLEDCountConstraints];
    }
    if (_sliderCard)
        [self setupSliderCardConstraints:showsLEDCount];
    [self setupSliderConstraints:!showsLEDCount];

    constraintsCreated = YES;
}

/**
 * Deactivates and clears all layout constraints.
 * Helper method to keep viewWillLayoutSubviews more readable.
 */
- (void)deactivateAllConstraints:(BOOL)isLegacyLEDs {
    [NSLayoutConstraint deactivateConstraints:_sliderConstraints];
    [NSLayoutConstraint deactivateConstraints:_sliderLabelConstraints];
    [NSLayoutConstraint deactivateConstraints:_sliderValueLabelConstraints];
    [NSLayoutConstraint deactivateConstraints:_lockSwitchConstraints];
    [NSLayoutConstraint deactivateConstraints:_lockSwitchLabelConstraints];
    [NSLayoutConstraint deactivateConstraints:_topCardConstraints];
    [NSLayoutConstraint deactivateConstraints:_sliderCardConstraints];
    [NSLayoutConstraint deactivateConstraints:_bottomCardConstraints];

    [_sliderConstraints removeAllObjects];
    [_sliderLabelConstraints removeAllObjects];
    [_sliderValueLabelConstraints removeAllObjects];
    [_lockSwitchConstraints removeAllObjects];
    [_lockSwitchLabelConstraints removeAllObjects];
    [_topCardConstraints removeAllObjects];
    [_sliderCardConstraints removeAllObjects];
    [_bottomCardConstraints removeAllObjects];

    if (!isLegacyLEDs) {
        [NSLayoutConstraint deactivateConstraints:_ledCountConstraints];
        [NSLayoutConstraint deactivateConstraints:_ledCountLabelConstraints];
        [_ledCountConstraints removeAllObjects];
        [_ledCountLabelConstraints removeAllObjects];
    }
}

/**
 * Sets up constraints for the lock switch and its label.
 */
- (void)setupLockSwitchConstraints {
    NSLayoutConstraint *cardLeading =
        [_topCard.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:16.0];
    NSLayoutConstraint *cardTrailing =
        [_topCard.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-16.0];
    NSLayoutConstraint *cardTop =
        [_topCard.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:12.0];

    [_topCardConstraints addObjectsFromArray:@[ cardLeading, cardTrailing, cardTop ]];
    [NSLayoutConstraint activateConstraints:_topCardConstraints];

    NSLayoutConstraint *titleLeading = [_titleLabel.leadingAnchor constraintEqualToAnchor:_topCard.leadingAnchor
                                                                                 constant:20.0];
    NSLayoutConstraint *titleTop = [_titleLabel.topAnchor constraintEqualToAnchor:_topCard.topAnchor constant:16.0];
    NSLayoutConstraint *subtitleLeading = [_subtitleLabel.leadingAnchor constraintEqualToAnchor:_topCard.leadingAnchor
                                                                                       constant:20.0];
    NSLayoutConstraint *subtitleTop = [_subtitleLabel.topAnchor constraintEqualToAnchor:_titleLabel.bottomAnchor
                                                                              constant:2.0];
    NSLayoutConstraint *switchTrailing = [_lockSwitch.trailingAnchor constraintEqualToAnchor:_topCard.trailingAnchor
                                                                                   constant:-20.0];
    NSLayoutConstraint *switchCenterY = [_lockSwitch.centerYAnchor constraintEqualToAnchor:_titleLabel.centerYAnchor];

    [_lockSwitchConstraints addObjectsFromArray:@[ titleLeading, titleTop, subtitleLeading, subtitleTop, switchTrailing,
                                                   switchCenterY ]];
    [NSLayoutConstraint activateConstraints:_lockSwitchConstraints];

    NSLayoutConstraint *labelLeading = [_lockSwitchLabel.leadingAnchor constraintEqualToAnchor:_topCard.leadingAnchor
                                                                                     constant:20.0];
    NSLayoutConstraint *labelTrailing = [_lockSwitchLabel.trailingAnchor constraintEqualToAnchor:_topCard.trailingAnchor
                                                                                       constant:-20.0];
    NSLayoutConstraint *labelTop =
        [_lockSwitchLabel.topAnchor constraintEqualToAnchor:_subtitleLabel.bottomAnchor constant:10.0];
    NSLayoutConstraint *cardBottom =
        [_topCard.bottomAnchor constraintEqualToAnchor:_lockSwitchLabel.bottomAnchor constant:16.0];

    [_lockSwitchLabelConstraints addObjectsFromArray:@[ labelLeading, labelTrailing, labelTop, cardBottom ]];
    [NSLayoutConstraint activateConstraints:_lockSwitchLabelConstraints];
}

/**
 * Sets up constraints for the LED count segmented control and its label.
 */
- (void)setupLEDCountConstraints {
    NSLayoutConstraint *cardLeading =
        [_bottomCard.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:16.0];
    NSLayoutConstraint *cardTrailing =
        [_bottomCard.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-16.0];
    NSLayoutConstraint *cardBottom =
        [_bottomCard.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor constant:-12.0];

    [_bottomCardConstraints addObjectsFromArray:@[ cardLeading, cardTrailing, cardBottom ]];
    [NSLayoutConstraint activateConstraints:_bottomCardConstraints];

    NSLayoutConstraint *labelCenterX = [_ledCountLabel.centerXAnchor constraintEqualToAnchor:_bottomCard.centerXAnchor];
    NSLayoutConstraint *labelTop = [_ledCountLabel.topAnchor constraintEqualToAnchor:_bottomCard.topAnchor constant:16.0];

    [_ledCountLabelConstraints addObjectsFromArray:@[ labelCenterX, labelTop ]];
    [NSLayoutConstraint activateConstraints:_ledCountLabelConstraints];

    NSLayoutConstraint *countCenterX = [_ledCount.centerXAnchor constraintEqualToAnchor:_bottomCard.centerXAnchor];
    NSLayoutConstraint *countTop = [_ledCount.topAnchor constraintEqualToAnchor:_ledCountLabel.bottomAnchor
                                                                      constant:10.0];
    NSLayoutConstraint *countWidth = [_ledCount.widthAnchor constraintEqualToConstant:200.0];
    NSLayoutConstraint *countBottom = [_bottomCard.bottomAnchor constraintEqualToAnchor:_ledCount.bottomAnchor
                                                                             constant:16.0];

    [_ledCountConstraints addObjectsFromArray:@[ countCenterX, countTop, countWidth, countBottom ]];
    [NSLayoutConstraint activateConstraints:_ledCountConstraints];
}

/**
 * Pins the sliders' card between the header card and the footer card. The sliders
 * themselves keep their absolute layout; the card is sized from the same chrome
 * metrics so the tracks always sit inside it.
 */
- (void)setupSliderCardConstraints:(BOOL)showsLEDCount {
    NSLayoutConstraint *cardLeading =
        [_sliderCard.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:16.0];
    NSLayoutConstraint *cardTrailing =
        [_sliderCard.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-16.0];
    NSLayoutConstraint *cardTop = [_sliderCard.topAnchor constraintEqualToAnchor:_topCard.bottomAnchor constant:12.0];

    NSMutableArray *constraints = [NSMutableArray arrayWithArray:@[ cardLeading, cardTrailing, cardTop ]];
    if (showsLEDCount && _bottomCard) {
        [constraints addObject:[_sliderCard.bottomAnchor constraintEqualToAnchor:_bottomCard.topAnchor
                                                                      constant:-12.0]];
    } else {
        [constraints addObject:[_sliderCard.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor
                                                                      constant:-12.0]];
    }

    [_sliderCardConstraints addObjectsFromArray:constraints];
    [NSLayoutConstraint activateConstraints:_sliderCardConstraints];
}

/** Height occupied by the header card (title, switch, status text) at the top of the screen. */
- (CGFloat)topChromeHeight {
    CGFloat safeTop = 0;
    if (@available(iOS 11.0, *))
        safeTop = self.view.safeAreaInsets.top;

    CGFloat titleLine = ceil(_titleLabel.font.lineHeight);
    CGFloat subtitleLine = ceil(_subtitleLabel.font.lineHeight);
    CGFloat labelHeight = ceil(_lockSwitchLabel.font.lineHeight) * _lockSwitchLabel.numberOfLines;

    // Card interior: 16pt padding + title + 2 + subtitle + 10 + status text + 16, plus 12pt gaps.
    CGFloat cardHeight = 16.0 + titleLine + 2.0 + subtitleLine + 10.0 + labelHeight + 16.0;
    return safeTop + 12.0 + cardHeight + 12.0;
}

/** Height occupied by the footer card (LED-count control), or plain bottom margin on legacy devices. */
- (CGFloat)bottomChromeHeight:(BOOL)isLegacyLEDs {
    CGFloat bottomSafe = 0;
    if (@available(iOS 11.0, *))
        bottomSafe = self.view.safeAreaInsets.bottom;

    if (isLegacyLEDs || !_ledCount)
        return bottomSafe + 24.0;

    CGFloat cardHeight =
        16.0 + ceil(_ledCountLabel.font.lineHeight) + 10.0 + _ledCount.intrinsicContentSize.height + 16.0;
    return bottomSafe + 12.0 + cardHeight + 12.0;
}

/**
 * Sets up constraints for LED sliders and their labels.
 * Sliders are rotated, so their layout width is the on-screen length and their
 * layout height is the on-screen thickness. Length fills the space between the
 * lock controls and the footer, up to kTLSliderMaxLength.
 */
- (void)setupSliderConstraints:(BOOL)isLegacyLEDs {
    if (_sliders.count == 0)
        return;

    CGFloat sliderWidth = kTLSliderWidth;
    UIFont *nameFont = _sliderLabels.firstObject.font;
    UIFont *valueFont = _sliderValueLabels.firstObject.font;
    CGFloat labelStack = kTLSliderLabelSpacing + ceil(nameFont.lineHeight) + kTLSliderValueSpacing +
                         ceil(valueFont.lineHeight);

    CGFloat viewHeight = self.view.bounds.size.height;
    CGFloat available = viewHeight - [self topChromeHeight] - [self bottomChromeHeight:isLegacyLEDs] -
                        kTLSliderGroupPadding * 2.0;
    CGFloat sliderLength = available - labelStack;
    if (sliderLength > kTLSliderMaxLength)
        sliderLength = kTLSliderMaxLength;
    if (sliderLength < 1.0)
        sliderLength = 1.0;

    CGFloat groupHeight = sliderLength + labelStack;
    CGFloat extraSpace = available - groupHeight;
    if (extraSpace < 0)
        extraSpace = 0;
    CGFloat sliderCenterY = [self topChromeHeight] + kTLSliderGroupPadding + extraSpace / 2.0 + sliderLength / 2.0;

    CGFloat totalSlidersWidth = _sliders.count * sliderWidth;
    CGFloat spacing = (self.view.bounds.size.width - totalSlidersWidth) / (_sliders.count + 1);
    CGFloat labelWidth = spacing + sliderWidth - 8.0;
    if (labelWidth < 1.0)
        labelWidth = 1.0;
    // Layout bottom sits at the unrotated edge. Shift the label down to the visual end of the track.
    CGFloat labelTopOffset = (sliderLength - sliderWidth) / 2.0 + kTLSliderLabelSpacing;

    for (NSInteger i = 0; i < _sliders.count; i++) {
        UISlider *slider = _sliders[i];

        NSLayoutConstraint *centerX =
            [slider.centerXAnchor constraintEqualToAnchor:self.view.leadingAnchor
                                                 constant:(i + 1) * spacing + i * sliderWidth + sliderWidth / 2];
        NSLayoutConstraint *centerY =
            [slider.centerYAnchor constraintEqualToAnchor:self.view.topAnchor constant:sliderCenterY];
        NSLayoutConstraint *width = [slider.widthAnchor constraintEqualToConstant:sliderLength];
        NSLayoutConstraint *height = [slider.heightAnchor constraintEqualToConstant:sliderWidth];

        [_sliderConstraints addObjectsFromArray:@[ centerX, centerY, width, height ]];

        UILabel *label = _sliderLabels[i];

        NSLayoutConstraint *labelCenterX = [label.centerXAnchor constraintEqualToAnchor:slider.centerXAnchor];
        NSLayoutConstraint *labelTop = [label.topAnchor constraintEqualToAnchor:slider.bottomAnchor
                                                                       constant:labelTopOffset];
        NSLayoutConstraint *labelWidthConstraint = [label.widthAnchor constraintEqualToConstant:labelWidth];

        [_sliderLabelConstraints addObjectsFromArray:@[ labelCenterX, labelTop, labelWidthConstraint ]];

        UILabel *valueLabel = _sliderValueLabels[i];

        NSLayoutConstraint *valueLabelCenterX = [valueLabel.centerXAnchor constraintEqualToAnchor:slider.centerXAnchor];
        NSLayoutConstraint *valueLabelTop = [valueLabel.topAnchor constraintEqualToAnchor:label.bottomAnchor
                                                                                 constant:kTLSliderValueSpacing];

        [_sliderValueLabelConstraints addObjectsFromArray:@[ valueLabelCenterX, valueLabelTop ]];
    }

    [NSLayoutConstraint activateConstraints:_sliderConstraints];
    [NSLayoutConstraint activateConstraints:_sliderLabelConstraints];
    [NSLayoutConstraint activateConstraints:_sliderValueLabelConstraints];
}

- (void)ledCountChanged:(UISegmentedControl *)sender {
    [[NSUserDefaults standardUserDefaults] setBool:sender.selectedSegmentIndex == 1 forKey:kTLQuadLEDsKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

- (void)sliderValueTapped:(UITapGestureRecognizer *)sender {
    if (!locked)
        return;
    UILabel *label = (UILabel *)sender.view;
    UISlider *slider = _sliders[label.tag];
    if (slider.value == 0)
        slider.value = slider.maximumValue;
    else
        slider.value = 0;
    [self sliderValueChanged:slider];
}

- (void)updateSliderValueLabel:(int)tag withValue:(int)value {
    UILabel *valueLabel = _sliderValueLabels[tag];
    valueLabel.text = [NSString stringWithFormat:@"%d", value];

    // Update accessibility value for better VoiceOver experience
    valueLabel.accessibilityValue = [NSString stringWithFormat:@"%d", value];

    // Update slider accessibility value
    UISlider *slider = _sliders[tag];
    slider.accessibilityValue = [NSString stringWithFormat:@"%d percent", (int)((value / slider.maximumValue) * 100)];
}

- (void)sliderValueChanged:(UISlider *)sender {
    int value = round(sender.value);
    if ([_deviceManager isLegacyLEDs]) {
        switch (sender.tag) {
            case 0:
                LEDLevel = sender.value / 100;
                break;
            case 1:
                WarmLEDPercentile = value;
                break;
        }
    } else if ([_deviceManager isSegmentedLEDs]) {
        switch (sender.tag) {
            case 0:
                CenterLEDLevel = value;
                break;
            case 1:
                CornerLEDLevel = value;
                break;
            case 2:
                SideLEDLevel = value;
                break;
        }
    } else {
        switch (sender.tag) {
            case 0:
                CoolLED0Level = value;
                break;
            case 1:
                CoolLED1Level = value;
                break;
            case 2:
                WarmLED0Level = value;
                break;
            case 3:
                WarmLED1Level = value;
                break;
        }
    }

    [self updateSliderValueLabel:sender.tag withValue:value];
    [self updateParameters];

    // Save state whenever slider value changes
    [self saveState];
}

- (void)lockStateChanged:(UISwitch *)sender {
    locked = sender.on;
    if (locked)
        [_deviceManager setupStream];
    else {
        if ([_deviceManager isSegmentedLEDs])
            [_deviceManager setSegmentedLEDCenter:0 corners:0 sides:0];
        else
            [_deviceManager setProperty:kTLPropertyTorchLevel value:@(0)];
        [_deviceManager releaseStream];
    }
    _lockSwitchLabel.text = [self switchLabel];

    // Update accessibility for lock switch
    _lockSwitch.accessibilityValue = locked ? @"On" : @"Off";

    for (UISlider *slider in _sliders) {
        slider.value = 0;
        [self sliderValueChanged:slider];
        slider.enabled = locked;

        // Update accessibility traits based on enabled state
        if (locked) {
            slider.accessibilityTraits = UIAccessibilityTraitAdjustable;
        } else {
            slider.accessibilityTraits = UIAccessibilityTraitAdjustable | UIAccessibilityTraitNotEnabled;
        }

        [slider setNeedsLayout];
    }

    // Save state when lock state changes
    [self saveState];
}

- (void)updateParameters {
    if ([_deviceManager isLegacyLEDs]) {
        NSNumber *torchLevelValue = @(LEDLevel);
        NSDictionary *torchColorValue = @{@"WarmLEDPercentile" : @(WarmLEDPercentile)};
        [_deviceManager setProperty:kTLPropertyTorchLevel value:torchLevelValue];
        [_deviceManager setProperty:kTLPropertyTorchColor value:torchColorValue];
    } else if ([_deviceManager isSegmentedLEDs]) {
        [_deviceManager setSegmentedLEDCenter:CenterLEDLevel corners:CornerLEDLevel sides:SideLEDLevel];
    } else {
        NSDictionary *params = @{
            @"CoolLED0Level" : @(CoolLED0Level),
            @"CoolLED1Level" : @(CoolLED1Level),
            @"WarmLED0Level" : @(WarmLED0Level),
            @"WarmLED1Level" : @(WarmLED1Level)
        };
        [_deviceManager setProperty:kTLPropertyTorchManualParameters value:params];
    }
}

@end
