//
//  QuickJSModuleHelper.h
//  qjs
//
//  Created by Purkylin King on 1/24/26.
//

#import <Foundation/Foundation.h>
#import "quickjs.h"

NS_ASSUME_NONNULL_BEGIN

JSModuleDef* JSValueGetModulePtr(JSValue v);

JSValue qjs_undefined(void);

NS_ASSUME_NONNULL_END
