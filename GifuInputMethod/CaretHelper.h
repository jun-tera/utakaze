#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

/// キャレット矩形を AquaSKK 方式（attributesForCharacterIndex）で引くための
/// ObjC ヘルパー（v0.22）。この API は例外を投げるクライアントがある
/// （AquaSKK のコメントに Twitter が例示されている）ため、Swift からは
/// 直接呼べず、@try/@catch で包んだここを経由する。
/// 取れた矩形の高さは、属性辞書のフォントの boundingRect の高さに
/// 付け替える（AquaSKK の SKKLayoutManager::inputFrame と同じ処理）。
@interface GifuCaretHelper : NSObject

/// 成功したら YES を返し、outRect に矩形を入れる。
/// クライアントが未対応・例外・nil のいずれかなら NO を返す。
+ (BOOL)rectForClient:(id)client index:(NSUInteger)index outRect:(NSRect *)outRect;

@end

NS_ASSUME_NONNULL_END
