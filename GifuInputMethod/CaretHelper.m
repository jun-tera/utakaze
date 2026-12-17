#import "CaretHelper.h"
#import <InputMethodKit/InputMethodKit.h>

@implementation GifuCaretHelper

+ (BOOL)rectForClient:(id)client index:(NSUInteger)index outRect:(NSRect *)outRect {
    @try {
        NSRect frame = NSZeroRect;
        NSDictionary *dict = [(id<IMKTextInput>)client attributesForCharacterIndex:index
                                                               lineHeightRectangle:&frame];
        if (dict == nil) {
            return NO;
        }
        NSFont *font = dict[NSFontAttributeName];
        if (font != nil) {
            frame.size.height = NSHeight([font boundingRectForFont]);
        }
        if (outRect != NULL) {
            *outRect = frame;
        }
        return YES;
    } @catch (NSException *exception) {
        return NO;
    }
}

@end
