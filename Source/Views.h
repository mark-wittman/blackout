#import "Hardware.h"

static const CGFloat kBlackoutWindowWidth = 452.0;
static const CGFloat kBlackoutContentWidth = 416.0;   // kBlackoutWindowWidth - 36
static const CGFloat kBlackoutCardInnerWidth = 392.0; // kBlackoutContentWidth - 24

typedef NS_ENUM(NSInteger, BlackoutTone) {
    BlackoutToneNeutral,
    BlackoutToneSuccess,
    BlackoutToneAccent,
    BlackoutToneWarning,
    BlackoutToneError
};

#pragma mark - Formatting & Appearance Helpers

static BOOL BlackoutAppearanceIsDark(NSAppearance *appearance) {
    NSAppearanceName match = [appearance bestMatchFromAppearancesWithNames:@[
        NSAppearanceNameAqua, NSAppearanceNameDarkAqua, NSAppearanceNameAccessibilityHighContrastAqua,
        NSAppearanceNameAccessibilityHighContrastDarkAqua
    ]];
    return [match isEqualToString:NSAppearanceNameDarkAqua] ||
           [match isEqualToString:NSAppearanceNameAccessibilityHighContrastDarkAqua];
}

static BOOL BlackoutAppearanceIsHighContrast(NSAppearance *appearance) {
    NSAppearanceName match = [appearance bestMatchFromAppearancesWithNames:@[
        NSAppearanceNameAqua, NSAppearanceNameDarkAqua, NSAppearanceNameAccessibilityHighContrastAqua,
        NSAppearanceNameAccessibilityHighContrastDarkAqua
    ]];
    return [match isEqualToString:NSAppearanceNameAccessibilityHighContrastAqua] ||
           [match isEqualToString:NSAppearanceNameAccessibilityHighContrastDarkAqua];
}

static NSColor *BlackoutCardFillColor(void) {
    return [NSColor colorWithName:nil
                  dynamicProvider:^NSColor *(NSAppearance *appearance) {
                      BOOL dark = BlackoutAppearanceIsDark(appearance);
                      BOOL highContrast = BlackoutAppearanceIsHighContrast(appearance);
                      if (dark) {
                          return [NSColor colorWithWhite:1.0 alpha:(highContrast ? 0.10 : 0.055)];
                      }
                      return [NSColor colorWithWhite:1.0 alpha:(highContrast ? 0.96 : 0.72)];
                  }];
}

static NSColor *BlackoutCardBorderColor(void) {
    return [NSColor colorWithName:nil
                  dynamicProvider:^NSColor *(NSAppearance *appearance) {
                      BOOL dark = BlackoutAppearanceIsDark(appearance);
                      BOOL highContrast = BlackoutAppearanceIsHighContrast(appearance);
                      if (dark) {
                          return [NSColor colorWithWhite:1.0 alpha:(highContrast ? 0.36 : 0.12)];
                      }
                      return [NSColor colorWithWhite:0.0 alpha:(highContrast ? 0.34 : 0.09)];
                  }];
}

static NSColor *BlackoutKeycapFillColor(void) {
    return [NSColor colorWithName:nil
                  dynamicProvider:^NSColor *(NSAppearance *appearance) {
                      BOOL dark = BlackoutAppearanceIsDark(appearance);
                      BOOL highContrast = BlackoutAppearanceIsHighContrast(appearance);
                      if (dark) {
                          return [NSColor colorWithWhite:1.0 alpha:(highContrast ? 0.18 : 0.10)];
                      }
                      return [NSColor colorWithWhite:0.0 alpha:(highContrast ? 0.08 : 0.045)];
                  }];
}

static NSColor *BlackoutKeycapBorderColor(void) {
    return [NSColor colorWithName:nil
                  dynamicProvider:^NSColor *(NSAppearance *appearance) {
                      BOOL dark = BlackoutAppearanceIsDark(appearance);
                      BOOL highContrast = BlackoutAppearanceIsHighContrast(appearance);
                      if (dark) {
                          return [NSColor colorWithWhite:1.0 alpha:(highContrast ? 0.48 : 0.22)];
                      }
                      return [NSColor colorWithWhite:0.0 alpha:(highContrast ? 0.45 : 0.16)];
                  }];
}

static NSColor *BlackoutToneColor(BlackoutTone tone) {
    switch (tone) {
    case BlackoutToneSuccess:
        return NSColor.systemGreenColor;
    case BlackoutToneAccent:
        return NSColor.controlAccentColor;
    case BlackoutToneWarning:
        return NSColor.systemOrangeColor;
    case BlackoutToneError:
        return NSColor.systemRedColor;
    case BlackoutToneNeutral:
        return NSColor.secondaryLabelColor;
    }
}

static NSColor *BlackoutToneFillColor(BlackoutTone tone) {
    return [NSColor colorWithName:nil
                  dynamicProvider:^NSColor *(NSAppearance *appearance) {
                      BOOL dark = BlackoutAppearanceIsDark(appearance);
                      BOOL highContrast = BlackoutAppearanceIsHighContrast(appearance);
                      CGFloat alpha = dark ? (highContrast ? 0.22 : 0.15) : (highContrast ? 0.16 : 0.10);
                      return [BlackoutToneColor(tone) colorWithAlphaComponent:alpha];
                  }];
}

static NSColor *BlackoutToneBorderColor(BlackoutTone tone) {
    return [NSColor colorWithName:nil
                  dynamicProvider:^NSColor *(NSAppearance *appearance) {
                      BOOL highContrast = BlackoutAppearanceIsHighContrast(appearance);
                      return [BlackoutToneColor(tone) colorWithAlphaComponent:(highContrast ? 0.65 : 0.30)];
                  }];
}

static NSImage *BlackoutSymbolImage(NSString *name, CGFloat pointSize, NSFontWeight weight,
                                    NSString *accessibilityDescription) {
    NSImage *image = [NSImage imageWithSystemSymbolName:name
                               accessibilityDescription:accessibilityDescription];
    if (!image)
        return nil;
    NSImageSymbolConfiguration *config = [NSImageSymbolConfiguration configurationWithPointSize:pointSize
                                                                                         weight:weight];
    NSImage *configured = [image imageWithSymbolConfiguration:config];
    NSImage *result = configured ?: image;
    result.template = YES;
    return result;
}

static void BlackoutActivateApp(void) {
    if (@available(macOS 14.0, *)) {
        [NSApp activate];
    } else {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        [NSApp activateIgnoringOtherApps:YES];
#pragma clang diagnostic pop
    }
}

static NSTextField *BlackoutMakeLabel(NSString *text, CGFloat size, NSFontWeight weight, NSColor *color) {
    NSTextField *label = [NSTextField labelWithString:text ?: @""];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.font = [NSFont systemFontOfSize:size weight:weight];
    label.textColor = color ?: NSColor.labelColor;
    label.lineBreakMode = NSLineBreakByWordWrapping;
    label.maximumNumberOfLines = 0;
    [label setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                    forOrientation:NSLayoutConstraintOrientationHorizontal];
    [label setContentCompressionResistancePriority:NSLayoutPriorityRequired
                                    forOrientation:NSLayoutConstraintOrientationVertical];
    return label;
}

static NSView *BlackoutMakeSeparator(void) {
    NSBox *line = [[NSBox alloc] initWithFrame:NSZeroRect];
    line.translatesAutoresizingMaskIntoConstraints = NO;
    line.boxType = NSBoxSeparator;
    line.accessibilityElement = NO;
    return line;
}

#pragma mark - Native Custom Views

@interface BlackoutSurfaceView : NSView
@property(nonatomic, strong) NSColor *fillColor;
@property(nonatomic, strong) NSColor *borderColor;
@property(nonatomic, assign) CGFloat cornerRadius;
@end

@implementation BlackoutSurfaceView
- (instancetype)initWithFrame:(NSRect)frameRect {
    if ((self = [super initWithFrame:frameRect])) {
        self.translatesAutoresizingMaskIntoConstraints = NO;
        _fillColor = BlackoutCardFillColor();
        _borderColor = BlackoutCardBorderColor();
        _cornerRadius = 10.0;
    }
    return self;
}
- (void)setFillColor:(NSColor *)fillColor {
    _fillColor = fillColor;
    self.needsDisplay = YES;
}
- (void)setBorderColor:(NSColor *)borderColor {
    _borderColor = borderColor;
    self.needsDisplay = YES;
}
- (void)setCornerRadius:(CGFloat)cornerRadius {
    _cornerRadius = cornerRadius;
    self.needsDisplay = YES;
}
- (void)drawRect:(NSRect)dirtyRect {
    NSRect rect = NSInsetRect(self.bounds, 0.5, 0.5);
    if (NSIsEmptyRect(rect))
        return;
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:rect
                                                         xRadius:self.cornerRadius
                                                         yRadius:self.cornerRadius];
    if (self.fillColor) {
        [self.fillColor setFill];
        [path fill];
    }
    if (self.borderColor) {
        path.lineWidth = 1.0;
        [self.borderColor setStroke];
        [path stroke];
    }
}
@end

@interface BlackoutStatusDot : NSView
@property(nonatomic, strong) NSColor *dotColor;
@end

@implementation BlackoutStatusDot
- (instancetype)initWithFrame:(NSRect)frameRect {
    if ((self = [super initWithFrame:frameRect])) {
        self.translatesAutoresizingMaskIntoConstraints = NO;
        _dotColor = NSColor.secondaryLabelColor;
    }
    return self;
}
- (BOOL)isAccessibilityElement {
    return NO;
}
- (NSSize)intrinsicContentSize {
    return NSMakeSize(7.0, 7.0);
}
- (void)setDotColor:(NSColor *)dotColor {
    _dotColor = dotColor;
    self.needsDisplay = YES;
}
- (void)drawRect:(NSRect)dirtyRect {
    if (!self.dotColor)
        return;
    [self.dotColor setFill];
    [[NSBezierPath bezierPathWithOvalInRect:self.bounds] fill];
}
@end

@interface BlackoutLevelBar : NSView
@property(nonatomic, assign) CGFloat fraction;
@property(nonatomic, assign) BOOL available;
@property(nonatomic, assign) BOOL dimmed;
@end

@implementation BlackoutLevelBar
- (instancetype)initWithFrame:(NSRect)frameRect {
    if ((self = [super initWithFrame:frameRect])) {
        self.translatesAutoresizingMaskIntoConstraints = NO;
    }
    return self;
}
- (BOOL)isAccessibilityElement {
    return NO;
}
- (NSSize)intrinsicContentSize {
    return NSMakeSize(NSViewNoIntrinsicMetric, 5.0);
}
- (void)setFraction:(CGFloat)fraction {
    _fraction = fmin(fmax(fraction, 0.0), 1.0);
    self.needsDisplay = YES;
}
- (void)setAvailable:(BOOL)available {
    _available = available;
    self.needsDisplay = YES;
}
- (void)setDimmed:(BOOL)dimmed {
    _dimmed = dimmed;
    self.needsDisplay = YES;
}
- (void)drawRect:(NSRect)dirtyRect {
    NSRect bounds = self.bounds;
    if (NSIsEmptyRect(bounds))
        return;
    CGFloat radius = bounds.size.height / 2.0;
    NSBezierPath *track = [NSBezierPath bezierPathWithRoundedRect:bounds xRadius:radius yRadius:radius];
    [NSColor.quaternaryLabelColor setFill];
    [track fill];

    if (self.available && self.fraction > 0.001) {
        CGFloat fillWidth = fmax(bounds.size.height, bounds.size.width * self.fraction);
        fillWidth = fmin(fillWidth, bounds.size.width);
        NSRect fillRect = NSMakeRect(bounds.origin.x, bounds.origin.y, fillWidth, bounds.size.height);
        NSBezierPath *fill = [NSBezierPath bezierPathWithRoundedRect:fillRect
                                                             xRadius:radius
                                                             yRadius:radius];
        NSColor *tint = self.dimmed ? NSColor.tertiaryLabelColor : NSColor.controlAccentColor;
        [tint setFill];
        [fill fill];
    }
}
@end

@interface BlackoutKeycapView : BlackoutSurfaceView {
    NSTextField *_label;
}
- (void)setKeyTitle:(NSString *)title available:(BOOL)available accessibilityLabel:(NSString *)a11yLabel;
@end

@implementation BlackoutKeycapView
- (instancetype)initWithFrame:(NSRect)frameRect {
    if ((self = [super initWithFrame:frameRect])) {
        self.fillColor = BlackoutKeycapFillColor();
        self.borderColor = BlackoutKeycapBorderColor();
        self.cornerRadius = 5.0;

        _label = BlackoutMakeLabel(@"", 11.5, NSFontWeightMedium, NSColor.labelColor);
        _label.alignment = NSTextAlignmentCenter;
        _label.maximumNumberOfLines = 1;
        _label.lineBreakMode = NSLineBreakByClipping;
        [_label setContentHuggingPriority:NSLayoutPriorityRequired
                           forOrientation:NSLayoutConstraintOrientationHorizontal];
        [_label setContentCompressionResistancePriority:NSLayoutPriorityRequired
                                         forOrientation:NSLayoutConstraintOrientationHorizontal];
        _label.accessibilityElement = NO;
        [self addSubview:_label];

        [NSLayoutConstraint activateConstraints:@[
            [_label.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:8.0],
            [_label.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-8.0],
            [_label.topAnchor constraintEqualToAnchor:self.topAnchor constant:2.5],
            [_label.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-2.5],
            [self.widthAnchor constraintGreaterThanOrEqualToConstant:34.0]
        ]];
        [self setContentHuggingPriority:NSLayoutPriorityRequired
                         forOrientation:NSLayoutConstraintOrientationHorizontal];
        [self setContentCompressionResistancePriority:NSLayoutPriorityRequired
                                       forOrientation:NSLayoutConstraintOrientationHorizontal];
    }
    return self;
}
- (BOOL)isAccessibilityElement {
    return YES;
}
- (NSAccessibilityRole)accessibilityRole {
    return NSAccessibilityStaticTextRole;
}
- (void)setKeyTitle:(NSString *)title available:(BOOL)available accessibilityLabel:(NSString *)a11yLabel {
    _label.stringValue = title ?: @"";
    _label.textColor = available ? NSColor.labelColor : NSColor.tertiaryLabelColor;
    self.accessibilityLabel = a11yLabel ?: title;
    self.accessibilityValue = title;
}
@end

@interface BlackoutStatusPill : BlackoutSurfaceView {
    BlackoutStatusDot *_dot;
    NSTextField *_label;
}
- (void)setTitle:(NSString *)title tone:(BlackoutTone)tone;
@end

@implementation BlackoutStatusPill
- (instancetype)initWithFrame:(NSRect)frameRect {
    if ((self = [super initWithFrame:frameRect])) {
        self.cornerRadius = 10.0;
        _dot = [[BlackoutStatusDot alloc] initWithFrame:NSZeroRect];
        _label = BlackoutMakeLabel(@"", 11.0, NSFontWeightMedium, NSColor.labelColor);
        _label.maximumNumberOfLines = 1;
        _label.accessibilityElement = NO;
        [_label setContentHuggingPriority:NSLayoutPriorityRequired
                           forOrientation:NSLayoutConstraintOrientationHorizontal];
        [_label setContentCompressionResistancePriority:NSLayoutPriorityRequired
                                         forOrientation:NSLayoutConstraintOrientationHorizontal];

        NSStackView *row = [NSStackView stackViewWithViews:@[ _dot, _label ]];
        row.translatesAutoresizingMaskIntoConstraints = NO;
        row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
        row.alignment = NSLayoutAttributeCenterY;
        row.spacing = 5.0;
        [self addSubview:row];

        [NSLayoutConstraint activateConstraints:@[
            [row.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:9.0],
            [row.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-9.0],
            [row.topAnchor constraintEqualToAnchor:self.topAnchor constant:4.0],
            [row.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-4.0]
        ]];
        [self setContentHuggingPriority:NSLayoutPriorityRequired
                         forOrientation:NSLayoutConstraintOrientationHorizontal];
        [self setContentCompressionResistancePriority:NSLayoutPriorityRequired
                                       forOrientation:NSLayoutConstraintOrientationHorizontal];
    }
    return self;
}
- (BOOL)isAccessibilityElement {
    return YES;
}
- (NSAccessibilityRole)accessibilityRole {
    return NSAccessibilityStaticTextRole;
}
- (void)setTitle:(NSString *)title tone:(BlackoutTone)tone {
    _dot.dotColor = BlackoutToneColor(tone);
    _label.stringValue = title ?: @"";
    self.fillColor = BlackoutToneFillColor(tone);
    self.borderColor = BlackoutToneBorderColor(tone);
    self.accessibilityLabel = @"Blackout status";
    self.accessibilityValue = title ?: @"";
}
@end

@interface BlackoutMetricCard : BlackoutSurfaceView {
    NSImageView *_iconView;
    NSTextField *_titleLabel;
    NSTextField *_valueLabel;
    BlackoutLevelBar *_bar;
    NSTextField *_captionLabel;
    NSString *_metricName;
}
- (instancetype)initWithTitle:(NSString *)title symbolName:(NSString *)symbolName;
- (void)updateWithLevel:(float)value caption:(NSString *)caption dimmed:(BOOL)dimmed;
@end

@implementation BlackoutMetricCard
- (instancetype)initWithTitle:(NSString *)title symbolName:(NSString *)symbolName {
    if ((self = [super initWithFrame:NSZeroRect])) {
        _metricName = [title copy];
        self.cornerRadius = 10.0;

        _iconView = [[NSImageView alloc] initWithFrame:NSZeroRect];
        _iconView.translatesAutoresizingMaskIntoConstraints = NO;
        _iconView.image = BlackoutSymbolImage(symbolName, 12.0, NSFontWeightMedium, nil);
        _iconView.contentTintColor = NSColor.secondaryLabelColor;
        _iconView.accessibilityElement = NO;
        [_iconView setContentHuggingPriority:NSLayoutPriorityRequired
                              forOrientation:NSLayoutConstraintOrientationHorizontal];

        _titleLabel = BlackoutMakeLabel(title, 11.0, NSFontWeightSemibold, NSColor.secondaryLabelColor);
        _titleLabel.maximumNumberOfLines = 1;
        _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _titleLabel.accessibilityElement = NO;

        NSStackView *titleRow = [NSStackView stackViewWithViews:@[ _iconView, _titleLabel ]];
        titleRow.translatesAutoresizingMaskIntoConstraints = NO;
        titleRow.orientation = NSUserInterfaceLayoutOrientationHorizontal;
        titleRow.alignment = NSLayoutAttributeCenterY;
        titleRow.spacing = 5.0;

        _valueLabel = BlackoutMakeLabel(@"—", 21.0, NSFontWeightSemibold, NSColor.labelColor);
        _valueLabel.font = [NSFont monospacedDigitSystemFontOfSize:21.0 weight:NSFontWeightSemibold];
        _valueLabel.maximumNumberOfLines = 1;
        _valueLabel.accessibilityElement = NO;

        _bar = [[BlackoutLevelBar alloc] initWithFrame:NSZeroRect];

        _captionLabel = BlackoutMakeLabel(@"", 11.0, NSFontWeightRegular, NSColor.secondaryLabelColor);
        _captionLabel.maximumNumberOfLines = 1;
        _captionLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _captionLabel.accessibilityElement = NO;

        NSStackView *stack =
            [NSStackView stackViewWithViews:@[ titleRow, _valueLabel, _bar, _captionLabel ]];
        stack.translatesAutoresizingMaskIntoConstraints = NO;
        stack.orientation = NSUserInterfaceLayoutOrientationVertical;
        stack.alignment = NSLayoutAttributeLeading;
        stack.spacing = 5.0;
        [stack setCustomSpacing:6.0 afterView:_valueLabel];
        [stack setCustomSpacing:6.0 afterView:_bar];
        [self addSubview:stack];

        [NSLayoutConstraint activateConstraints:@[
            [stack.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:12.0],
            [stack.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-12.0],
            [stack.topAnchor constraintEqualToAnchor:self.topAnchor constant:10.0],
            [stack.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-10.0],
            [_bar.widthAnchor constraintEqualToAnchor:stack.widthAnchor],
            [_valueLabel.heightAnchor constraintEqualToConstant:26.0]
        ]];
    }
    return self;
}
- (BOOL)isAccessibilityElement {
    return YES;
}
- (NSAccessibilityRole)accessibilityRole {
    return NSAccessibilityStaticTextRole;
}
- (void)updateWithLevel:(float)value caption:(NSString *)caption dimmed:(BOOL)dimmed {
    BOOL available = isfinite(value) && value >= 0.f;
    NSString *formatted = level(value);
    _valueLabel.stringValue = formatted;
    if (available) {
        _valueLabel.font = [NSFont monospacedDigitSystemFontOfSize:21.0 weight:NSFontWeightSemibold];
        _valueLabel.textColor =
            (dimmed || value <= 0.001f) ? NSColor.secondaryLabelColor : NSColor.labelColor;
        _bar.available = YES;
        _bar.fraction = fmin(fmax(value, 0.0), 1.0);
        _bar.dimmed = dimmed;
    } else {
        _valueLabel.font = [NSFont systemFontOfSize:14.0 weight:NSFontWeightMedium];
        _valueLabel.textColor = NSColor.tertiaryLabelColor;
        _bar.available = NO;
        _bar.fraction = 0.0;
        _bar.dimmed = NO;
    }
    _captionLabel.hidden = !caption.length;
    _captionLabel.stringValue = caption ?: @"";
    self.accessibilityLabel = _metricName;
    self.accessibilityValue =
        caption.length > 0 ? [NSString stringWithFormat:@"%@, %@", formatted, caption] : formatted;
}
@end

@interface BlackoutSettingsViewController : NSViewController
@property(nonatomic, copy) dispatch_block_t onCancel;
@end

@implementation BlackoutSettingsViewController
- (void)loadView {
    self.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, kBlackoutWindowWidth, 100)];
}
- (void)cancelOperation:(id)sender {
    if (self.onCancel)
        self.onCancel();
}
@end
