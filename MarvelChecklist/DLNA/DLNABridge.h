//
//  DLNABridge.h
//  MarvelChecklist
//
//  p15：MRDLNA 是 Objective-C 库，单例方法叫 `+sharedMRDLNAManager`。
//  Clang importer 对 `shared…` 工厂方法的 Swift 重命名依赖命名启发式，
//  这里用一层极薄的桥把它固定成 `DLNABridge.manager`，避免 Swift 侧猜名字。
//  除取单例外不包装任何逻辑：搜索 / 投屏 / 停止仍直接调 MRDLNA 的方法。
//

#import <Foundation/Foundation.h>
#import "MRDLNA.h"

NS_ASSUME_NONNULL_BEGIN

@interface DLNABridge : NSObject

/// 全进程唯一的 MRDLNA 管理器（内部就是 `[MRDLNA sharedMRDLNAManager]`）。
@property (class, nonatomic, readonly) MRDLNA *manager;

@end

NS_ASSUME_NONNULL_END