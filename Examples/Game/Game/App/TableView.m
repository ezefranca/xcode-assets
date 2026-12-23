#import "TableView.h"
#import "GeneratedAssetSymbols.h"

@implementation TableView

- (void)load {
    UIImage *cue = [UIImage imageNamed:@"cue"];
    UIImage *cushion = [UIImage imageNamed:ACImageNameCushion];
    NSString *levels = [[NSBundle mainBundle] pathForResource:@"levels" ofType:@"json"];
    NSLog(@"%@ %@ %@", cue, cushion, levels);
}

- (UIImage *)sparkAtIndex:(int)index {
    return [UIImage imageNamed:[NSString stringWithFormat:@"spark_%d", index]];
}

@end
