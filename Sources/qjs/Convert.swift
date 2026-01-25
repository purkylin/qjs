//
//  Convert.swift
//  qjs
//
//  Created by Purkylin King on 1/25/26.
//

import Foundation
import QuickJS
import QuickJSModule

extension JSValue {
    var isBoolean: Bool {
        return JS_IsBool(self)
    }
    
    var isNumber: Bool {
        return JS_IsNumber(self)
    }
    
    var isString: Bool {
        return JS_IsString(self)
    }
    
    var isNil: Bool {
        return JS_IsNull(self) || JS_IsUndefined(self)
    }
    
    var isObject: Bool {
        return JS_IsObject(self)
    }
    
    func convert(ctx: OpaquePointer) -> Any? {
        if JS_IsNull(self) || JS_IsUndefined(self) {
            return nil
        }

        // boolean
        if JS_IsBool(self) {
            return JS_ToBool(ctx, self)
        }

        // number (integer or float)
        if JS_IsNumber(self) {
            // 尝试作为整数转换
            var int32Val: Int32 = 0
            if JS_ToInt32(ctx, &int32Val, self) == 0 {
                // 检查是否真的是整数（没有小数部分）
                var floatVal: Double = 0
                JS_ToFloat64(ctx, &floatVal, self)
                if Double(int32Val) == floatVal {
                    return Int(int32Val)
                }
            }
            // 作为浮点数处理
            var num: Double = 0
            JS_ToFloat64(ctx, &num, self)
            return num
        }

        // string
        if JS_IsString(self) {
            guard let cstr = JS_ToCString(ctx, self) else {
                return ""
            }
            defer { JS_FreeCString(ctx, cstr) }
            return String(cString: cstr)
        }

        // function
        if JS_IsFunction(ctx, self) {
            return "[Function]"
        }

        // symbol
        if JS_IsSymbol(self) {
            return "[Symbol]"
        }

        // object / array → JSON stringify
        if JS_IsObject(self) {
            let jsonVal = JS_JSONStringify(ctx, self, qjs_undefined(), qjs_undefined())
            defer { JS_FreeValue(ctx, jsonVal) }

            if JS_IsException(jsonVal) {
                return "[Unserializable Object]"
            }

            guard let cstr = JS_ToCString(ctx, jsonVal) else { return "[Invalid JSON]" }
            defer { JS_FreeCString(ctx, cstr) }

            let jsonString = String(cString: cstr)
            if let data = jsonString.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) {
                return obj
            }
            return jsonString
        }

        return "[Unknown]"
    }
}

// MARK: - Swift to JSValue Conversion

extension Optional where Wrapped == Any {
    /// 将 Swift 值转换为 JSValue
    func toJSValue(ctx: OpaquePointer) -> JSValue {
        guard let value = self else {
            return qjs_undefined()
        }
        
        switch value {
        case is NSNull:
            return qjs_undefined()
            
        case let boolValue as Bool:
            return JS_NewBool(ctx, boolValue)
            
        case let intValue as Int:
            return JS_NewInt64(ctx, Int64(intValue))
            
        case let int32Value as Int32:
            return JS_NewInt32(ctx, int32Value)
            
        case let int64Value as Int64:
            return JS_NewInt64(ctx, int64Value)
            
        case let doubleValue as Double:
            return JS_NewFloat64(ctx, doubleValue)
            
        case let floatValue as Float:
            return JS_NewFloat64(ctx, Double(floatValue))
            
        case let stringValue as String:
            return stringValue.withCString { JS_NewString(ctx, $0) }
            
        case let arrayValue as [Any]:
            let jsArray = JS_NewArray(ctx)
            for (index, element) in arrayValue.enumerated() {
                let jsElement = Optional(element).toJSValue(ctx: ctx)
                JS_SetPropertyUint32(ctx, jsArray, UInt32(index), jsElement)
            }
            return jsArray
            
        case let dictValue as [String: Any]:
            let jsObject = JS_NewObject(ctx)
            for (key, val) in dictValue {
                let jsVal = Optional(val).toJSValue(ctx: ctx)
                _ = key.withCString { JS_SetPropertyStr(ctx, jsObject, $0, jsVal) }
            }
            return jsObject
            
        default:
            // 尝试将其他类型转为字符串
            let stringValue = String(describing: value)
            return stringValue.withCString { JS_NewString(ctx, $0) }
        }
    }
}
