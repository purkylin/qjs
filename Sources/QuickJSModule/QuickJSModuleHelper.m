//
//  QuickJSModuleHelper.m
//  qjs
//
//  Created by Purkylin King on 1/24/26.
//

#import "QuickJSModuleHelper.h"
#import "quickjs.h"

JSModuleDef* JSValueGetModulePtr(JSValue v) {
    return JS_VALUE_GET_PTR(v);
}

JSValue qjs_undefined(void) {
    return JS_UNDEFINED;
}
