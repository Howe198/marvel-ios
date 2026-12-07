//
//  DLNABridge.m
//  MarvelChecklist
//

#import "DLNABridge.h"

@implementation DLNABridge

+ (MRDLNA *)manager {
    return [MRDLNA sharedMRDLNAManager];
}

@end