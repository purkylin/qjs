//
//  QuickJSEngine.swift
//  qjs
//
//  Created by Purkylin King on 1/23/26.
//

import Foundation
import QuickJS

// MARK: - QuickJS Helper Functions

/// Helper to wrap non-Sendable values when we know they are safe to pass
private struct UnsafeSendable<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}

/// 创建 JS undefined 值 (C 宏在 Swift 中不可用)
private func jsUndefined(ctx: OpaquePointer) -> JSValue {
    return "undefined".withCString { JS_Eval(ctx, $0, strlen($0), "", 0) }
}

/// 创建 JS null 值 (C 宏在 Swift 中不可用)
private func jsNull(ctx: OpaquePointer) -> JSValue {
    return "null".withCString { JS_Eval(ctx, $0, strlen($0), "", 0) }
}

// MARK: - QuickJS Engine

/// QuickJS 引擎封装 - 支持 async/await、函数注入、模块加载
/// - Note: 此类非线程安全，请确保在同一线程上使用
public final class QuickJSEngine: @unchecked Sendable {
    private let runtime: OpaquePointer
    private let context: OpaquePointer
    
    /// 注入函数注册表 - 通过名称查找 Swift 函数
    nonisolated(unsafe) var functionRegistry: [String: ([Any]) -> Any?] = [:]
    
    /// Promise 回调存储
    fileprivate var promiseCallbacks: [Int: (Result<UnsafeSendable<Any?>, Error>) -> Void] = [:]
    fileprivate var nextCallbackId: Int = 0
    
    public init() {
        // 创建运行时
        guard let rt = JS_NewRuntime() else {
            fatalError("无法创建 QuickJS 运行时")
        }
        self.runtime = rt
        
        // 创建上下文
        guard let ctx = JS_NewContext(rt) else {
            JS_FreeRuntime(rt)
            fatalError("无法创建 QuickJS 上下文")
        }
        self.context = ctx
        
        // 将 self 存储到 context opaque，供 C 回调使用
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        JS_SetContextOpaque(ctx, selfPtr)
        
        // 注入基础 polyfills
        setupPolyfills()
    }
    
    deinit {
        JS_FreeContext(context)
        JS_FreeRuntime(runtime)
    }
    
    // MARK: - Polyfills
    
    private func setupPolyfills() {
        setupConsole()
        setupTimers()
        setupModuleSystem()
    }
    
    private func setupConsole() {
        // 注入 console.log/error/warn
        injectFunction(name: "__native_log__") { args in
            let message = args.map { self.stringValue($0) }.joined(separator: " ")
            print("📝 [JS]: \(message)")
            return nil
        }
        
        try? evaluate("""
            globalThis.console = {
                log: function() {
                    __native_log__.apply(null, Array.prototype.slice.call(arguments));
                },
                error: function() {
                    __native_log__.apply(null, ['[ERROR]'].concat(Array.prototype.slice.call(arguments)));
                },
                warn: function() {
                    __native_log__.apply(null, ['[WARN]'].concat(Array.prototype.slice.call(arguments)));
                },
                info: function() {
                    __native_log__.apply(null, ['[INFO]'].concat(Array.prototype.slice.call(arguments)));
                }
            };
        """)
    }
    
    private func setupTimers() {
        // 注入 setTimeout (简化版，仅支持 0 延迟用于 Promise microtask)
        injectFunction(name: "__native_setTimeout__") { args in
            // 在 QuickJS 中，setTimeout 的回调会被添加到 job queue
            // 这里我们返回一个 timer ID，实际的定时功能需要更复杂的实现
            return 0
        }
        
        try? evaluate("""
            globalThis.setTimeout = function(callback, delay) {
                // 简化实现：立即将回调加入 microtask 队列
                Promise.resolve().then(callback);
                return __native_setTimeout__(delay || 0);
            };
            
            globalThis.setInterval = function(callback, interval) {
                // 简化实现：不支持真正的 interval
                console.warn('setInterval is not fully supported');
                return 0;
            };
            
            globalThis.clearTimeout = function(id) {};
            globalThis.clearInterval = function(id) {};
        """)
    }
    
    private func setupModuleSystem() {
        // CommonJS 风格的模块系统
        try? evaluate("""
            globalThis.__modules__ = {};
            
            globalThis.require = function(name) {
                if (globalThis.__modules__[name]) {
                    return globalThis.__modules__[name].exports;
                }
                throw new Error('Module not found: ' + name);
            };
            
            globalThis.registerModule = function(name, factory) {
                var module = { exports: {} };
                globalThis.__modules__[name] = module;
                factory(module, module.exports, globalThis.require);
                return module.exports;
            };
            
            // ES Module style exports
            globalThis.exports = {};
            globalThis.module = { exports: globalThis.exports };
        """)
    }
    
    private func stringValue(_ value: Any) -> String {
        if let str = value as? String {
            return str
        } else if let num = value as? Double {
            if num == num.rounded() && num < Double(Int.max) {
                return String(Int(num))
            }
            return String(num)
        } else if let bool = value as? Bool {
            return bool ? "true" : "false"
        } else if let array = value as? [Any] {
            return "[" + array.map { stringValue($0) }.joined(separator: ", ") + "]"
        } else if let dict = value as? [String: Any] {
            let pairs = dict.map { "\($0.key): \(stringValue($0.value))" }
            return "{" + pairs.joined(separator: ", ") + "}"
        }
        return String(describing: value)
    }
    
    // MARK: - Evaluation
    
    /// 执行 JavaScript 代码
    @discardableResult
    public func evaluate(_ code: String, filename: String = "eval") throws -> Any? {
        let result = code.withCString { codePtr in
            filename.withCString { filenamePtr in
                JS_Eval(context, codePtr, strlen(codePtr), filenamePtr, Int32(JS_EVAL_TYPE_GLOBAL))
            }
        }
        
        // 执行 pending jobs (处理 Promise microtasks)
        executePendingJobs()
        
        // 检查异常
        if JS_IsException(result) {
            let error = getException() ?? QuickJSError.evaluationFailed
            JS_FreeValue(context, result)
            throw error
        }
        
        let value = convertToSwift(result)
        JS_FreeValue(context, result)
        return value
    }
    
    /// 执行 JavaScript 代码（模块模式）
    @discardableResult
    public func evaluateModule(_ code: String, filename: String = "module") throws -> Any? {
        let result = code.withCString { codePtr in
            filename.withCString { filenamePtr in
                JS_Eval(context, codePtr, strlen(codePtr), filenamePtr,
                       Int32(JS_EVAL_TYPE_MODULE))
            }
        }
        
        executePendingJobs()
        
        if JS_IsException(result) {
            let error = getException() ?? QuickJSError.evaluationFailed
            JS_FreeValue(context, result)
            throw error
        }
        
        let value = convertToSwift(result)
        JS_FreeValue(context, result)
        return value
    }
    
    /// 执行所有 pending jobs（Promise microtasks）
    private func executePendingJobs() {
        var ctx: OpaquePointer?
        while true {
            let ret = JS_ExecutePendingJob(runtime, &ctx)
            if ret <= 0 {
                if ret < 0 {
                    // Job 执行出错
                    if let c = ctx {
                        let exception = JS_GetException(c)
                        if let errorStr = JS_ToCString(c, exception) {
                            print("❌ Job Error: \(String(cString: errorStr))")
                            JS_FreeCString(c, errorStr)
                        }
                        JS_FreeValue(c, exception)
                    }
                }
                break
            }
        }
    }
    
    // MARK: - Function Injection
    
    /// 注入 Swift 函数到 JavaScript 全局作用域
    public func injectFunction(name: String, function: @escaping ([Any]) -> Any?) {
        // 存入注册表
        functionRegistry[name] = function
        
        // 创建函数名字符串作为 func_data
        let nameValue = name.withCString { JS_NewString(context, $0) }
        
        // 使用 JS_NewCFunctionData，将函数名作为数据传递给回调
        var funcData = [nameValue]
        let jsFunc = funcData.withUnsafeMutableBufferPointer { dataPtr in
            name.withCString { namePtr in
                JS_NewCFunctionData2(context, nativeFunctionDataCallback, namePtr, 0, 0, 1, dataPtr.baseAddress)
            }
        }
        
        // 设置到全局对象
        let global = JS_GetGlobalObject(context)
        _ = name.withCString { namePtr in
            JS_SetPropertyStr(context, global, namePtr, jsFunc)
        }
        JS_FreeValue(context, global)
    }
    
    /// 注入 Swift 异步函数（返回 Promise）
    public func injectAsyncFunction(name: String, function: @escaping @Sendable ([Any]) async throws -> Any?) {
        injectFunction(name: name) { [weak self] args in
            guard let self = self else { return nil }
            let argsBox = UnsafeSendable(args)
            
            // 创建 Promise
            let promiseCode = """
                (function() {
                    var resolve, reject;
                    var promise = new Promise(function(res, rej) {
                        resolve = res;
                        reject = rej;
                    });
                    promise.__resolve__ = resolve;
                    promise.__reject__ = reject;
                    return promise;
                })()
            """
            
            let promiseResult = promiseCode.withCString { codePtr in
                JS_Eval(self.context, codePtr, strlen(codePtr), "promise", Int32(JS_EVAL_TYPE_GLOBAL))
            }
            
            // 获取 resolve 和 reject
            let resolveFunc = "__resolve__".withCString { JS_GetPropertyStr(self.context, promiseResult, $0) }
            let rejectFunc = "__reject__".withCString { JS_GetPropertyStr(self.context, promiseResult, $0) }
            
            // 复制 Promise 用于返回（因为原始的会被 free）
            let promiseDup = JS_DupValue(self.context, promiseResult)
            
            // 异步执行
            Task { @MainActor [weak self, argsBox] in
                guard let self = self else { return }
                do {
                    let result = try await function(argsBox.value)
                    let jsResult = self.convertToJS(result)
                    var callArgs = [jsResult]
                    _ = callArgs.withUnsafeMutableBufferPointer { argsPtr in
                        JS_Call(self.context, resolveFunc, jsUndefined(ctx: self.context), 1, argsPtr.baseAddress)
                    }
                    JS_FreeValue(self.context, jsResult)
                } catch {
                    let errorStr = error.localizedDescription.withCString { JS_NewString(self.context, $0) }
                    var callArgs = [errorStr]
                    _ = callArgs.withUnsafeMutableBufferPointer { argsPtr in
                        JS_Call(self.context, rejectFunc, jsUndefined(ctx: self.context), 1, argsPtr.baseAddress)
                    }
                    JS_FreeValue(self.context, errorStr)
                }
                
                JS_FreeValue(self.context, resolveFunc)
                JS_FreeValue(self.context, rejectFunc)
                JS_FreeValue(self.context, promiseResult)
                
                self.executePendingJobs()
            }
            
            // 返回 Promise 对象
            return self.convertToSwift(promiseDup)
        }
    }
    
    // MARK: - Function Calling
    
    /// 调用 JavaScript 函数
    public func call(function name: String, arguments: [Any] = []) -> Any? {
        let global = JS_GetGlobalObject(context)
        defer { JS_FreeValue(context, global) }
        
        let funcValue = name.withCString { JS_GetPropertyStr(context, global, $0) }
        defer { JS_FreeValue(context, funcValue) }
        
        guard JS_IsFunction(context, funcValue) else {
            print("❌ Function '\(name)' not found")
            return nil
        }
        
        var jsArgs = arguments.map { convertToJS($0) }
        let argsCount = Int32(jsArgs.count)
        defer { jsArgs.forEach { JS_FreeValue(context, $0) } }
        
        let result = jsArgs.withUnsafeMutableBufferPointer { argsPtr in
            JS_Call(context, funcValue, global, argsCount, argsPtr.baseAddress)
        }
        
        executePendingJobs()
        
        if JS_IsException(result) {
            handleException()
            JS_FreeValue(context, result)
            return nil
        }
        
        let value = convertToSwift(result)
        JS_FreeValue(context, result)
        return value
    }
    
    /// 调用 JavaScript 异步函数（返回 Promise 的函数）
    public func callAsync(function name: String, arguments: [Any] = []) async throws -> Any? {
        return try await withCheckedThrowingContinuation { [weak self] continuation in
            guard let self = self else {
                continuation.resume(throwing: QuickJSError.engineDeallocated)
                return
            }
            
            let global = JS_GetGlobalObject(self.context)
            let funcValue = name.withCString { JS_GetPropertyStr(self.context, global, $0) }
            
            guard JS_IsFunction(self.context, funcValue) else {
                JS_FreeValue(self.context, funcValue)
                JS_FreeValue(self.context, global)
                continuation.resume(throwing: QuickJSError.functionNotFound(name))
                return
            }
            
            var jsArgs = arguments.map { self.convertToJS($0) }
            let argsCount = Int32(jsArgs.count)
            
            let result = jsArgs.withUnsafeMutableBufferPointer { argsPtr in
                JS_Call(self.context, funcValue, global, argsCount, argsPtr.baseAddress)
            }
            
            jsArgs.forEach { JS_FreeValue(self.context, $0) }
            JS_FreeValue(self.context, funcValue)
            JS_FreeValue(self.context, global)
            
            if JS_IsException(result) {
                handleException()
                JS_FreeValue(context, result)
                continuation.resume(throwing: QuickJSError.evaluationFailed)
                return
            }
            
            // 检查是否是 Promise
            if isPromise(result) {
                handlePromise(result, continuation: continuation)
            } else {
                let value = convertToSwift(result)
                JS_FreeValue(context, result)
                continuation.resume(returning: value)
            }
        }
    }
    
    // MARK: - Promise Handling
    
    private func isPromise(_ value: JSValue) -> Bool {
        let thenProp = "then".withCString { JS_GetPropertyStr(context, value, $0) }
        let isFunc = JS_IsFunction(context, thenProp)
        JS_FreeValue(context, thenProp)
        return isFunc
    }
    
    private func handlePromise(_ promise: JSValue, continuation: CheckedContinuation<Any?, Error>) {
        // 创建回调 ID
        let callbackId = nextCallbackId
        nextCallbackId += 1
        
        // 存储 continuation
        promiseCallbacks[callbackId] = { result in
            switch result {
            case .success(let valueBox):
                continuation.resume(returning: valueBox.value)
            case .failure(let error):
                continuation.resume(throwing: error)
            }
        }
        
        // 注入处理 Promise 的回调函数
        let handlerName = "__promiseHandler_\(callbackId)__"
        let errorHandlerName = "__promiseErrorHandler_\(callbackId)__"
        
        injectFunction(name: handlerName) { [weak self] args in
            guard let self = self else { return nil }
            let value = args.first
            if let callback = self.promiseCallbacks.removeValue(forKey: callbackId) {
                callback(.success(UnsafeSendable(value)))
            }
            return nil
        }
        
        injectFunction(name: errorHandlerName) { [weak self] args in
            guard let self = self else { return nil }
            let errorMessage = (args.first as? String) ?? "Unknown error"
            if let callback = self.promiseCallbacks.removeValue(forKey: callbackId) {
                callback(.failure(QuickJSError.jsException(errorMessage)))
            }
            return nil
        }
        
        // 调用 promise.then().catch()
        let thenProp = "then".withCString { JS_GetPropertyStr(context, promise, $0) }
        let global = JS_GetGlobalObject(context)
        let handlerFunc = handlerName.withCString { JS_GetPropertyStr(context, global, $0) }
        
        var thenArgs = [handlerFunc]
        let promiseWithThen = thenArgs.withUnsafeMutableBufferPointer { argsPtr in
            JS_Call(context, thenProp, promise, 1, argsPtr.baseAddress)
        }
        JS_FreeValue(context, thenProp)
        
        let catchProp = "catch".withCString { JS_GetPropertyStr(context, promiseWithThen, $0) }
        let errorHandlerFunc = errorHandlerName.withCString { JS_GetPropertyStr(context, global, $0) }
        
        var catchArgs = [errorHandlerFunc]
        let finalPromise = catchArgs.withUnsafeMutableBufferPointer { argsPtr in
            JS_Call(context, catchProp, promiseWithThen, 1, argsPtr.baseAddress)
        }
        
        JS_FreeValue(context, catchProp)
        JS_FreeValue(context, promiseWithThen)
        JS_FreeValue(context, finalPromise)
        JS_FreeValue(context, global)
        JS_FreeValue(context, promise)
        
        // 执行 pending jobs 以开始 Promise 处理
        executePendingJobs()
    }
    
    // MARK: - Value Conversion: Swift → JS
    
    public func convertToJS(_ value: Any?) -> JSValue {
        guard let value = value else {
            return jsNull(ctx: context)
        }
        
        switch value {
        case let str as String:
            return str.withCString { JS_NewString(context, $0) }
            
        case let num as Double:
            return JS_NewFloat64(context, num)
            
        case let num as Float:
            return JS_NewFloat64(context, Double(num))
            
        case let num as Int:
            return JS_NewInt64(context, Int64(num))
            
        case let num as Int64:
            return JS_NewInt64(context, num)
            
        case let num as Int32:
            return JS_NewInt32(context, num)
            
        case let bool as Bool:
            return JS_NewBool(context, bool)
            
        case let array as [Any]:
            let jsArray = JS_NewArray(context)
            for (index, element) in array.enumerated() {
                let jsElement = convertToJS(element)
                JS_SetPropertyUint32(context, jsArray, UInt32(index), jsElement)
            }
            return jsArray
            
        case let dict as [String: Any]:
            let jsObject = JS_NewObject(context)
            for (key, val) in dict {
                let jsValue = convertToJS(val)
                _ = key.withCString { keyPtr in
                    JS_SetPropertyStr(context, jsObject, keyPtr, jsValue)
                }
            }
            return jsObject
            
        default:
            // 对于未知类型，尝试转换为字符串
            let str = String(describing: value)
            return str.withCString { JS_NewString(context, $0) }
        }
    }
    
    // MARK: - Value Conversion: JS → Swift
    
    public func convertToSwift(_ jsValue: JSValue) -> Any? {
        if JS_IsNull(jsValue) || JS_IsUndefined(jsValue) {
            return nil
        }
        
        if JS_IsBool(jsValue) {
            return JS_ToBool(context, jsValue) != 0
        }
        
        if JS_IsNumber(jsValue) {
            var val: Double = 0
            _ = JS_ToFloat64(context, &val, jsValue)
            // 如果是整数，返回 Int
            if val == val.rounded() && val >= Double(Int.min) && val <= Double(Int.max) {
                return Int(val)
            }
            return val
        }
        
        if JS_IsString(jsValue) {
            if let cStr = JS_ToCString(context, jsValue) {
                let str = String(cString: cStr)
                JS_FreeCString(context, cStr)
                return str
            }
            return nil
        }
        
        if JS_IsArray(jsValue) {
            return convertArrayToSwift(jsValue)
        }
        
        if JS_IsObject(jsValue) {
            // 检查是否是 Promise
            if isPromise(jsValue) {
                // Promise 作为特殊对象处理
                return nil
            }
            return convertObjectToSwift(jsValue)
        }
        
        return nil
    }
    
    private func convertArrayToSwift(_ jsArray: JSValue) -> [Any] {
        var result: [Any] = []
        
        let lengthProp = "length".withCString { JS_GetPropertyStr(context, jsArray, $0) }
        var length: Int64 = 0
        _ = JS_ToInt64(context, &length, lengthProp)
        JS_FreeValue(context, lengthProp)
        
        for i in 0..<Int(length) {
            let element = JS_GetPropertyUint32(context, jsArray, UInt32(i))
            if let value = convertToSwift(element) {
                result.append(value)
            }
            JS_FreeValue(context, element)
        }
        
        return result
    }
    
    private func convertObjectToSwift(_ jsObject: JSValue) -> [String: Any] {
        var result: [String: Any] = [:]
        
        // 获取对象的所有属性名
        var plen: UInt32 = 0
        var ptab: UnsafeMutablePointer<JSPropertyEnum>?
        
        let flags = Int32(JS_GPN_STRING_MASK | JS_GPN_ENUM_ONLY)
        if JS_GetOwnPropertyNames(context, &ptab, &plen, jsObject, flags) == 0 {
            if let properties = ptab {
                for i in 0..<Int(plen) {
                    let prop = properties[i]
                    
                    // 获取属性名
                    let keyAtom = prop.atom
                    let keyStr = JS_AtomToCString(context, keyAtom)
                    
                    if let keyPtr = keyStr {
                        let key = String(cString: keyPtr)
                        JS_FreeCString(context, keyPtr)
                        
                        // 获取属性值
                        let value = JS_GetProperty(context, jsObject, keyAtom)
                        if let swiftValue = convertToSwift(value) {
                            result[key] = swiftValue
                        }
                        JS_FreeValue(context, value)
                    }
                    
                    JS_FreeAtom(context, keyAtom)
                }
                js_free(context, properties)
            }
        }
        
        return result
    }
    
    // MARK: - Error Handling
    
    private func getException() -> QuickJSError? {
        let exception = JS_GetException(context)
        defer { JS_FreeValue(context, exception) }
        
        if let errorStr = JS_ToCString(context, exception) {
            let error = String(cString: errorStr)
            JS_FreeCString(context, errorStr)
            
            // 获取堆栈
            var stackMessage = ""
            let stackProp = "stack".withCString { JS_GetPropertyStr(context, exception, $0) }
            if !JS_IsUndefined(stackProp) {
                if let stackStr = JS_ToCString(context, stackProp) {
                    stackMessage = String(cString: stackStr)
                    JS_FreeCString(context, stackStr)
                }
            }
            JS_FreeValue(context, stackProp)
            
            print("❌ JS Error: \(error)\n\(stackMessage)")
            return QuickJSError.jsException(error) // Can include stack if we want
        }
        return nil
    }
    private func handleException() {
        _ = getException()
    }
    
    // MARK: - Module Loading
    
    /// 注册一个 CommonJS 模块
    public func registerModule(name: String, factory: @escaping ([String: Any]) -> [String: Any]) {
        injectFunction(name: "__registerModule_\(name)__") { _ in
            let exports = factory([:])
            return exports
        }
        
        try? evaluate("""
            registerModule('\(name)', function(module, exports, require) {
                var nativeExports = __registerModule_\(name)__();
                for (var key in nativeExports) {
                    exports[key] = nativeExports[key];
                }
            });
        """)
    }
    
    /// 加载并执行 JavaScript 文件
    public func loadScript(from url: URL) throws {
        let code = try String(contentsOf: url, encoding: .utf8)
        try evaluate(code, filename: url.lastPathComponent)
    }
    
    /// 加载并执行 Bundle 中的 JavaScript 文件
    public func loadScript(named name: String, extension ext: String = "js") throws {
        guard let url = Bundle.main.url(forResource: name, withExtension: ext) else {
            throw QuickJSError.moduleNotFound(name)
        }
        try loadScript(from: url)
    }
    
    /// 加载并注册 CommonJS 模块 (支持 require('name'))
    public func loadCommonJSModule(name: String, code: String) throws {
        // 保存旧的 module/exports
        try evaluate("var __old_module = globalThis.module; var __old_exports = globalThis.exports;")
        
        // 重置 module/exports
        try evaluate("globalThis.exports = {}; globalThis.module = { exports: globalThis.exports };")
        
        // 执行代码
        try evaluate(code, filename: name)
        
        // 注册模块
        try evaluate("globalThis.__modules__['\(name)'] = globalThis.module;")
        
        // 恢复
        try evaluate("globalThis.module = __old_module; globalThis.exports = __old_exports;")
        
        // 清理临时变量
        try evaluate("delete globalThis.__old_module; delete globalThis.__old_exports;")
    }
    
    /// 加载并注册 CommonJS 模块 (从 URL)
    public func loadCommonJSModule(name: String, from url: URL) throws {
        let code = try String(contentsOf: url, encoding: .utf8)
        try loadCommonJSModule(name: name, code: code)
    }
    
    /// 加载并注册 CommonJS 模块 (从 Bundle)
    public func loadCommonJSModule(name: String) throws {
        guard let url = Bundle.main.url(forResource: name, withExtension: "js") else {
            throw QuickJSError.moduleNotFound(name)
        }
        
        let code = try String(contentsOf: url, encoding: .utf8)
        try loadCommonJSModule(name: name, code: code)
    }
}

// MARK: - Native Function Callback

/// 通用 C 回调函数 - 处理所有注入的 Swift 函数
/// 签名对应 JSCFunctionData: (ctx, this_val, argc, argv, magic, func_data) -> JSValue
private let nativeFunctionDataCallback: @convention(c) (
    OpaquePointer?,                     // ctx
    JSValue,                            // this_val
    Int32,                              // argc
    UnsafeMutablePointer<JSValue>?,     // argv
    Int32,                              // magic
    UnsafeMutablePointer<JSValue>?      // func_data
) -> JSValue = { ctx, thisVal, argc, argv, magic, funcData in
    guard let ctx = ctx,
          let opaque = JS_GetContextOpaque(ctx) else {
        return JSValue()
    }
    
    let engine = Unmanaged<QuickJSEngine>.fromOpaque(opaque).takeUnretainedValue()
    
    // 从 func_data 获取函数名
    guard let funcData = funcData,
          let cStr = JS_ToCString(ctx, funcData[0]) else {
        print("❌ Cannot get function name from func_data")
        return jsUndefined(ctx: ctx)
    }
    let funcName = String(cString: cStr)
    JS_FreeCString(ctx, cStr)
    
    // 查找注册的函数
    guard let function = engine.functionRegistry[funcName] else {
        print("❌ Function '\(funcName)' not found in registry")
        return jsUndefined(ctx: ctx)
    }
    
    // 转换参数
    var args: [Any] = []
    if let argv = argv {
        for i in 0..<Int(argc) {
            if let value = engine.convertToSwift(argv[i]) {
                args.append(value)
            } else {
                args.append(NSNull())
            }
        }
    }
    
    // 调用 Swift 函数
    let result = function(args)
    
    // 转换返回值
    return engine.convertToJS(result)
}

// MARK: - Errors

public enum QuickJSError: Error, LocalizedError {
    case engineDeallocated
    case contextNotAvailable
    case functionNotFound(String)
    case moduleNotFound(String)
    case jsException(String)
    case evaluationFailed
    case unknownError
    
    public var errorDescription: String? {
        switch self {
        case .engineDeallocated:
            return "QuickJS engine was deallocated"
        case .contextNotAvailable:
            return "JavaScript context is not available"
        case .functionNotFound(let name):
            return "JavaScript function '\(name)' not found"
        case .moduleNotFound(let name):
            return "Module '\(name)' not found"
        case .jsException(let message):
            return "JavaScript error: \(message)"
        case .evaluationFailed:
            return "JavaScript evaluation failed"
        case .unknownError:
            return "Unknown JavaScript error"
        }
    }
}

// MARK: - Convenience Extensions

extension QuickJSEngine {
    /// 获取全局变量的值
    func getGlobal(_ name: String) -> Any? {
        let global = JS_GetGlobalObject(context)
        defer { JS_FreeValue(context, global) }
        
        let value = name.withCString { JS_GetPropertyStr(context, global, $0) }
        defer { JS_FreeValue(context, value) }
        
        return convertToSwift(value)
    }
    
    /// 设置全局变量
    func setGlobal(_ name: String, value: Any?) {
        let global = JS_GetGlobalObject(context)
        let jsValue = convertToJS(value)
        
        _ = name.withCString { namePtr in
            JS_SetPropertyStr(context, global, namePtr, jsValue)
        }
        
        JS_FreeValue(context, global)
    }
}
