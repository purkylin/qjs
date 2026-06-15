//
//  QuickJSEngine.swift
//  qjs
//
//  Created by Purkylin King on 1/23/26.
//

import Foundation
import QuickJS
import QuickJSModule

public enum JSRoot: Equatable {
    case global
    case module(String)
}

public struct JSPath: ExpressibleByArrayLiteral, ExpressibleByStringLiteral, Equatable {
    public let segments: [String]
    
    public init(arrayLiteral elements: String...) {
        self.segments = elements
    }
    
    public init(stringLiteral value: String) {
        self.init(value)
    }
    
    public init(_ dottedPath: String) {
        self.segments = dottedPath.split(separator: ".").map(String.init)
    }
    
    public init(_ segments: [String]) {
        self.segments = segments
    }
}

public class QuickJSEngine {
    private let rt: OpaquePointer
    private let ctx: OpaquePointer
    private var moduleNamespaces: [String: JSValue] = [:]

    public init() {
        self.rt = JS_NewRuntime()
        self.ctx = JS_NewContext(rt)
        
        setupModuleLoader()
        setupPolyfills()
    }
    
    deinit {
        releaseLoadedModules()
        
        // 清理全局注册表中该引擎的条目
        cleanupRegisteredFunctions()
        
        // 释放 context 和 runtime
        // 注意：JS_SetPropertyStr 接管了注入函数的所有权，
        // 它们会在 context 释放时自动清理，不需要手动释放
        JS_FreeContext(ctx)
        JS_FreeRuntime(rt)
    }
    
    private func setupPolyfills() {
        setupConsole()
    }
    
    // MARK: - Module Loading
    
    /// 设置模块搜索的基础路径
    /// - Parameter path: 模块文件所在目录的 URL
    public func setModulesBasePath(_ path: URL) {
        let key = "\(engineId):basePath"
        moduleConfigRegistry[key] = path.path
    }
    
    /// 注册一个模块（通过源代码）
    /// - Parameters:
    ///   - name: 模块名称（import 时使用的名称）
    ///   - code: 模块的 JavaScript 源代码
    public func registerModule(name: String, code: String) {
        let key = "\(engineId):module:\(name)"
        moduleCodeRegistry[key] = code
        unloadModule(name)
        setupModuleLoader()
    }

    /// Sets a host-side module resolver for imports that cannot be found in the
    /// registered modules, file system base path, or app bundle.
    ///
    /// The resolver is called synchronously by QuickJS while a module is being
    /// compiled, so callers should load scripts from a local cache or run module
    /// loading away from the main actor when network access is involved.
    public func setModuleResolver(_ resolver: ((String) -> String?)?) {
        let key = "\(engineId):resolver"
        moduleResolverRegistry[key] = resolver
    }
    
    /// 配置模块加载器
    private func setupModuleLoader() {
        JS_SetModuleLoaderFunc(rt, nil, esModuleLoader, nil)
    }
}

// MARK: - Module Registry (Global)

/// 全局模块代码注册表 (key: "engineId:module:moduleName" -> code)
nonisolated(unsafe) private var moduleCodeRegistry: [String: String] = [:]
/// 全局模块配置注册表 (key: "engineId:basePath" -> path)
nonisolated(unsafe) private var moduleConfigRegistry: [String: String] = [:]
/// 全局模块解析器注册表 (key: "engineId:resolver" -> source resolver)
nonisolated(unsafe) private var moduleResolverRegistry: [String: ((String) -> String?)?] = [:]

private func resolveModuleSource(engineId: String, moduleName: String) -> String? {
    let moduleKey = "\(engineId):module:\(moduleName)"
    if let registeredCode = moduleCodeRegistry[moduleKey] {
        return registeredCode
    }
    
    if let basePath = moduleConfigRegistry["\(engineId):basePath"] {
        let baseURL = URL(fileURLWithPath: basePath)
        let extensions = ["", ".js", ".mjs"]
        for ext in extensions {
            let fileURL = baseURL.appendingPathComponent(moduleName + ext)
            if let fileCode = try? String(contentsOf: fileURL, encoding: .utf8) {
                return fileCode
            }
        }
    }
    
    if let url = Bundle.main.url(forResource: moduleName, withExtension: nil) ??
        Bundle.main.url(forResource: moduleName, withExtension: "js") {
        return try? String(contentsOf: url, encoding: .utf8)
    }

    if let resolver = moduleResolverRegistry["\(engineId):resolver"] ?? nil,
       let resolvedCode = resolver(moduleName) {
        moduleCodeRegistry[moduleKey] = resolvedCode
        return resolvedCode
    }
    
    return nil
}

/// ES 模块加载器回调
private func esModuleLoader(
    _ ctx: OpaquePointer?,
    _ moduleName: UnsafePointer<CChar>?,
    _ opaque: UnsafeMutableRawPointer?
) -> OpaquePointer? {
    guard let ctx = ctx else { return nil }
    
    let name = moduleName.flatMap { String(cString: $0) } ?? ""
    guard !name.isEmpty else { return nil }
    
    // 使用 ctx 指针地址作为 engineId
    let engineId = "\(UInt(bitPattern: ctx))"

    guard let moduleCode = resolveModuleSource(engineId: engineId, moduleName: name) else {
        let message = "could not load module '\(name)'"
        let errorValue = message.withCString { JS_NewString(ctx, $0) }
        _ = JS_Throw(ctx, errorValue)
        return nil
    }
    
    // 编译模块
    let module = moduleCode.withCString { codePtr in
        JS_Eval(ctx, codePtr, strlen(codePtr), moduleName, JS_EVAL_TYPE_MODULE | JS_EVAL_FLAG_COMPILE_ONLY)
    }
    
    if JS_IsException(module) {
        return nil
    }
    
    if !JS_IsModule(module) {
        JS_FreeValue(ctx, module)
        return nil
    }
    
    return JSValueGetModulePtr(module)
}

extension QuickJSEngine {
    fileprivate var engineId: String {
        // 使用 ctx 指针地址作为唯一标识
        return "\(UInt(bitPattern: ctx))"
    }

    @discardableResult
    public func evaluate(_ code: String, filename: String = "eval") throws -> Any? {
        let result = code.withCString { codePtr in
            filename.withCString { filenamePtr in
                JS_Eval(ctx, codePtr, strlen(codePtr), filenamePtr, JS_EVAL_TYPE_GLOBAL)
            }
        }
        
        if JS_IsException(result) {
            JS_FreeValue(ctx, result)
            throw getException() ?? QuickJSError.evaluationFailed
        }
        
        defer { JS_FreeValue(ctx, result) }
        
        try executePendingJobs()
        
        if JS_HasException(ctx) {
            throw getException() ?? QuickJSError.unknownError
        }
        
        return result.convert(ctx: ctx)
    }
    
    @discardableResult
    public func evaluate(bundleFilename: String) throws -> Any? {
        guard let url = Bundle.main.url(forResource: bundleFilename, withExtension: nil, subdirectory: "js") else {
            fatalError("not found file")
        }
        
        let code = try String(contentsOf: url, encoding: .utf8)
        return try evaluate(code, filename: bundleFilename)
    }
    
    public func loadModule(_ name: String) throws {
        guard moduleNamespaces[name] == nil else {
            return
        }
        
        guard let code = resolveModuleSource(engineId: engineId, moduleName: name) else {
            throw QuickJSError.moduleNotFound(name)
        }
        
        let namespace = try compileModule(code, filename: name)
        moduleNamespaces[name] = namespace
    }
    
    public func unloadModule(_ name: String) {
        guard let namespace = moduleNamespaces.removeValue(forKey: name) else {
            return
        }
        
        JS_FreeValue(ctx, namespace)
    }
    
    public func isModuleLoaded(_ name: String) -> Bool {
        moduleNamespaces[name] != nil
    }
    
    /// 执行所有 pending jobs（Promise microtasks）
    private func executePendingJobs() throws {
        var ctx: OpaquePointer?
        while true {
            let ret = JS_ExecutePendingJob(rt, &ctx)
            if ret <= 0 {
                if ret < 0 {
                    // Job 执行出错
                    if let c = ctx {
                        let exception = JS_GetException(c)
                        defer { JS_FreeValue(c, exception) }
                        if let errorStr = JS_ToCString(c, exception) {
                            let error = String(cString: errorStr)
                            JS_FreeCString(c, errorStr)
                            // Throw immediately to propagate
                            throw QuickJSError.jsException(error)
                        }
                    }
                    throw QuickJSError.unknownError
                }
                break
            }
        }
    }
    
    private func getException() -> QuickJSError? {
        guard JS_HasException(ctx) else {
            return nil
        }
        
        let exception = JS_GetException(ctx)
        defer { JS_FreeValue(ctx, exception) }
        
        if let errorStr = JS_ToCString(ctx, exception) {
            let error = String(cString: errorStr)
            JS_FreeCString(ctx, errorStr)
            
            // 获取堆栈
            var stackMessage = ""
            let stackProp = "stack".withCString { JS_GetPropertyStr(ctx, exception, $0) }
            if !JS_IsUndefined(stackProp) {
                if let stackStr = JS_ToCString(ctx, stackProp) {
                    stackMessage = String(cString: stackStr)
                    JS_FreeCString(ctx, stackStr)
                }
            }
            JS_FreeValue(ctx, stackProp)
            
            if stackMessage.isEmpty {
                print("❌ JS Error: \(error)")
            } else {
                print("❌ JS Error: \(error)\n\(stackMessage)")
            }
            return QuickJSError.jsException(error)
        }
        
        return nil
    }
    
    private func compileModule(_ code: String, filename: String) throws -> JSValue {
        let compiled = code.withCString { codePtr in
            filename.withCString { filenamePtr in
                JS_Eval(ctx, codePtr, strlen(codePtr), filenamePtr, JS_EVAL_TYPE_MODULE | JS_EVAL_FLAG_COMPILE_ONLY)
            }
        }
        
        if JS_IsException(compiled) {
            JS_FreeValue(ctx, compiled)
            throw getException() ?? QuickJSError.evaluationFailed
        }
        
        let moduleDef = JSValueGetModulePtr(compiled)
        let evalResult = JS_EvalFunction(ctx, compiled)
        if JS_IsException(evalResult) {
            JS_FreeValue(ctx, evalResult)
            throw getException() ?? QuickJSError.evaluationFailed
        }
        defer { JS_FreeValue(ctx, evalResult) }
        
        try ensureModuleEvaluationSucceeded(evalResult)
        
        let namespace = JS_GetModuleNamespace(ctx, moduleDef)
        if JS_IsException(namespace) {
            JS_FreeValue(ctx, namespace)
            throw getException() ?? QuickJSError.evaluationFailed
        }
        
        return namespace
    }
    
    private func ensureModuleEvaluationSucceeded(_ evalResult: JSValue) throws {
        try executePendingJobs()
        
        if JS_HasException(ctx) {
            throw getException() ?? QuickJSError.unknownError
        }
        
        guard JS_IsPromise(evalResult) else {
            return
        }
        
        switch JS_PromiseState(ctx, evalResult) {
        case JS_PROMISE_FULFILLED:
            return
            
        case JS_PROMISE_REJECTED:
            let errorValue = JS_PromiseResult(ctx, evalResult)
            defer { JS_FreeValue(ctx, errorValue) }
            throw jsError(from: errorValue)
            
        case JS_PROMISE_PENDING:
            throw QuickJSError.jsException("Module evaluation is still pending")
            
        default:
            throw QuickJSError.unknownError
        }
    }
    
    private func jsError(from value: JSValue) -> QuickJSError {
        if let errorStr = JS_ToCString(ctx, value) {
            var error = String(cString: errorStr)
            JS_FreeCString(ctx, errorStr)
            
            let stackValue = JS_GetPropertyStr(ctx, value, "stack")
            defer { JS_FreeValue(ctx, stackValue) }
            
            if !JS_IsUndefined(stackValue), let stackStr = JS_ToCString(ctx, stackValue) {
                error += "\nStack Trace:\n\(String(cString: stackStr))"
                JS_FreeCString(ctx, stackStr)
            }
            
            return .jsException(error)
        }
        
        return .unknownError
    }
    
    private func releaseLoadedModules() {
        for (_, namespace) in moduleNamespaces {
            JS_FreeValue(ctx, namespace)
        }
        moduleNamespaces.removeAll()
    }
    
    private func describe(root: JSRoot, path: JSPath) -> String {
        switch root {
        case .global:
            return path.segments.joined(separator: ".")
        case .module(let name):
            let joined = path.segments.joined(separator: ".")
            return joined.isEmpty ? "module(\(name))" : "module(\(name)).\(joined)"
        }
    }
    
    private func rootValue(for root: JSRoot) throws -> JSValue {
        switch root {
        case .global:
            return JS_GetGlobalObject(ctx)
        case .module(let name):
            guard let namespace = moduleNamespaces[name] else {
                throw QuickJSError.moduleNotLoaded(name)
            }
            return JS_DupValue(ctx, namespace)
        }
    }
    
    private func resolveContainer(
        segments: ArraySlice<String>,
        from root: JSRoot,
        allowMissing: Bool
    ) throws -> JSValue? {
        var current = try rootValue(for: root)
        var traversed: [String] = []
        
        for segment in segments {
            if JS_IsUndefined(current) || JS_IsNull(current) {
                JS_FreeValue(ctx, current)
                if allowMissing {
                    return nil
                }
                throw QuickJSError.propertyNotFound(describe(root: root, path: JSPath(traversed)))
            }
            
            guard JS_IsObject(current) else {
                let path = JSPath(traversed)
                JS_FreeValue(ctx, current)
                throw QuickJSError.notAnObject(describe(root: root, path: path))
            }
            
            let next = segment.withCString { JS_GetPropertyStr(ctx, current, $0) }
            if JS_IsException(next) {
                JS_FreeValue(ctx, current)
                throw getException() ?? QuickJSError.unknownError
            }
            
            JS_FreeValue(ctx, current)
            current = next
            traversed.append(segment)
        }
        
        return current
    }
    
    private func resolveValue(_ path: JSPath, from root: JSRoot) throws -> JSValue {
        guard !path.segments.isEmpty else {
            throw QuickJSError.invalidPath
        }
        
        guard let value = try resolveContainer(segments: ArraySlice(path.segments), from: root, allowMissing: false) else {
            throw QuickJSError.propertyNotFound(describe(root: root, path: path))
        }
        return value
    }
    
    private func resolveParent(_ path: JSPath, from root: JSRoot, allowMissing: Bool) throws -> (holder: JSValue, key: String)? {
        guard let key = path.segments.last, !key.isEmpty else {
            throw QuickJSError.invalidPath
        }
        
        let parentSegments = path.segments.dropLast()
        if parentSegments.isEmpty {
            return (try rootValue(for: root), key)
        }
        
        guard let holder = try resolveContainer(segments: parentSegments, from: root, allowMissing: allowMissing) else {
            return nil
        }
        
        if JS_IsUndefined(holder) || JS_IsNull(holder) {
            JS_FreeValue(ctx, holder)
            return nil
        }
        
        guard JS_IsObject(holder) else {
            let holderPath = JSPath(Array(parentSegments))
            JS_FreeValue(ctx, holder)
            throw QuickJSError.notAnObject(describe(root: root, path: holderPath))
        }
        
        return (holder, key)
    }
    
    private func setupConsole() {
        injectFunction(name: "__native_log__") { args in
            // args 已经是转换好的 Swift 类型 (String, Double, Array, Dictionary 等)
            guard !args.isEmpty else { return nil }
            
            let message = args.map { "\($0)" }.joined(separator: " ")
            print("[JS]: \(message)")
            
            return nil
        }
        
        _ = try? evaluate("""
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
    
}

// MARK: - Native Function Registry

/// 全局注册表，用于存储 Swift 函数闭包
/// Key 格式: "engineId:functionName"
nonisolated(unsafe) private var nativeFunctionRegistry: [String: ([Any]) -> Any?] = [:]
nonisolated(unsafe) private var nativeAsyncFunctionRegistry: [String: ([Any]) async throws -> Any?] = [:]

/// C 回调函数 - 同步版本
private func syncNativeFunctionCallback(
    _ ctx: OpaquePointer?,
    _ thisVal: JSValue,
    _ argc: Int32,
    _ argv: UnsafeMutablePointer<JSValue>?,
    _ magic: Int32,
    _ funcData: UnsafeMutablePointer<JSValue>?
) -> JSValue {
    guard let ctx = ctx, let funcData = funcData else {
        return qjs_undefined()
    }
    
    // 从 funcData[0] 获取注册 key
    let keyValue = funcData[0]
    guard let keyCStr = JS_ToCString(ctx, keyValue) else {
        return qjs_undefined()
    }
    let key = String(cString: keyCStr)
    JS_FreeCString(ctx, keyCStr)
    
    // 查找对应的 Swift 函数
    guard let swiftFunc = nativeFunctionRegistry[key] else {
        print("❌ Native function not found: \(key)")
        return qjs_undefined()
    }
    
    // 转换参数
    var args: [Any] = []
    for i in 0..<Int(argc) {
        if let argPtr = argv?.advanced(by: i) {
            let arg = argPtr.pointee
            args.append(arg.convert(ctx: ctx) ?? NSNull())
        }
    }
    
    // 调用 Swift 函数
    let result = swiftFunc(args)
    
    // 转换返回值
    return result.toJSValue(ctx: ctx)
}

/// C 回调函数 - async 版本（返回 Promise）
private func asyncNativeFunctionCallback(
    _ ctx: OpaquePointer?,
    _ thisVal: JSValue,
    _ argc: Int32,
    _ argv: UnsafeMutablePointer<JSValue>?,
    _ magic: Int32,
    _ funcData: UnsafeMutablePointer<JSValue>?
) -> JSValue {
    guard let ctx = ctx, let funcData = funcData else {
        return qjs_undefined()
    }
    
    // 从 funcData[0] 获取注册 key
    let keyValue = funcData[0]
    guard let keyCStr = JS_ToCString(ctx, keyValue) else {
        return qjs_undefined()
    }
    let key = String(cString: keyCStr)
    JS_FreeCString(ctx, keyCStr)
    
    // 查找对应的 Swift 函数
    guard let swiftFunc = nativeAsyncFunctionRegistry[key] else {
        print("❌ Native async function not found: \(key)")
        return qjs_undefined()
    }
    
    // 转换参数
    var args: [Any] = []
    for i in 0..<Int(argc) {
        if let argPtr = argv?.advanced(by: i) {
            let arg = argPtr.pointee
            args.append(arg.convert(ctx: ctx) ?? NSNull())
        }
    }
    
    // 创建 Promise
    var resolvingFuncs: [JSValue] = [qjs_undefined(), qjs_undefined()]
    let promise = resolvingFuncs.withUnsafeMutableBufferPointer { ptr in
        JS_NewPromiseCapability(ctx, ptr.baseAddress)
    }
    
    // 复制 resolve 和 reject 函数
    let resolveFunc = JS_DupValue(ctx, resolvingFuncs[0])
    let rejectFunc = JS_DupValue(ctx, resolvingFuncs[1])
    
    // 使用 nonisolated(unsafe) 包装来规避 Swift 6 的 Sendable 检查
    // 这是安全的，因为我们保证 QuickJS 操作都在主线程执行
    nonisolated(unsafe) let capturedCtx = ctx
    let capturedResolve = resolveFunc
    let capturedReject = rejectFunc
    nonisolated(unsafe) let capturedArgs = args
    nonisolated(unsafe) let capturedSwiftFunc = swiftFunc
    
    // 在异步任务中执行
    Task { @MainActor in
        do {
            let result = try await capturedSwiftFunc(capturedArgs)
            
            // 调用 resolve
            let jsResult = result.toJSValue(ctx: capturedCtx)
            var callArgs = [jsResult]
            _ = callArgs.withUnsafeMutableBufferPointer { argsPtr in
                JS_Call(capturedCtx, capturedResolve, qjs_undefined(), 1, argsPtr.baseAddress)
            }
            JS_FreeValue(capturedCtx, jsResult)
            JS_FreeValue(capturedCtx, capturedResolve)
            JS_FreeValue(capturedCtx, capturedReject)
        } catch {
            // 调用 reject
            let errorMsg = error.localizedDescription
            let jsError = errorMsg.withCString { JS_NewString(capturedCtx, $0) }
            var callArgs = [jsError]
            _ = callArgs.withUnsafeMutableBufferPointer { argsPtr in
                JS_Call(capturedCtx, capturedReject, qjs_undefined(), 1, argsPtr.baseAddress)
            }
            JS_FreeValue(capturedCtx, jsError)
            JS_FreeValue(capturedCtx, capturedResolve)
            JS_FreeValue(capturedCtx, capturedReject)
        }
    }
    
    // 释放临时的 resolving funcs
    JS_FreeValue(ctx, resolvingFuncs[0])
    JS_FreeValue(ctx, resolvingFuncs[1])
    
    return promise
}

extension QuickJSEngine {
    /// 注入同步函数到 JavaScript 全局对象
    public func injectFunction(name: String, function: @escaping ([Any]) -> Any?) {
        let key = "\(engineId):\(name)"
        nativeFunctionRegistry[key] = function
        
        // 创建包含 key 的 JS 字符串作为 funcData
        let keyValue = key.withCString { JS_NewString(ctx, $0) }
        var funcData = [keyValue]
        
        let jsFunc = funcData.withUnsafeMutableBufferPointer { dataPtr -> JSValue in
            return name.withCString { namePtr in
                JS_NewCFunctionData2(ctx, syncNativeFunctionCallback, namePtr, 0, 0, 1, dataPtr.baseAddress)
            }
        }
        
        let global = JS_GetGlobalObject(ctx)
        _ = name.withCString { namePtr in
            JS_SetPropertyStr(ctx, global, namePtr, jsFunc)
        }
        JS_FreeValue(ctx, global)
    }
    
    /// 注入异步函数到 JavaScript 全局对象（返回 Promise）
    public func injectAsyncFunction(name: String, function: @escaping ([Any]) async throws -> Any?) {
        let key = "\(engineId):\(name)"
        nativeAsyncFunctionRegistry[key] = function
        
        // 创建包含 key 的 JS 字符串作为 funcData
        let keyValue = key.withCString { JS_NewString(ctx, $0) }
        var funcData = [keyValue]
        
        let jsFunc = funcData.withUnsafeMutableBufferPointer { dataPtr -> JSValue in
            return name.withCString { namePtr in
                JS_NewCFunctionData2(ctx, asyncNativeFunctionCallback, namePtr, 0, 0, 1, dataPtr.baseAddress)
            }
        }
        
        let global = JS_GetGlobalObject(ctx)
        _ = name.withCString { namePtr in
            JS_SetPropertyStr(ctx, global, namePtr, jsFunc)
        }
        JS_FreeValue(ctx, global)
    }
    
    public func get(_ path: JSPath, from root: JSRoot = .global) throws -> Any? {
        let value = try resolveValue(path, from: root)
        defer { JS_FreeValue(ctx, value) }
        return value.convert(ctx: ctx)
    }
    
    public func set(_ path: JSPath, value: Any?, on root: JSRoot = .global) throws {
        guard let (holder, key) = try resolveParent(path, from: root, allowMissing: false) else {
            throw QuickJSError.propertyNotFound(describe(root: root, path: path))
        }
        defer { JS_FreeValue(ctx, holder) }
        
        let jsValue = value.toJSValue(ctx: ctx)
        let result = key.withCString { JS_SetPropertyStr(ctx, holder, $0, jsValue) }
        if result < 0 {
            throw getException() ?? QuickJSError.unknownError
        }
    }
    
    public func has(_ path: JSPath, on root: JSRoot = .global) throws -> Bool {
        guard let (holder, key) = try resolveParent(path, from: root, allowMissing: true) else {
            return false
        }
        defer { JS_FreeValue(ctx, holder) }
        
        let atom = JS_NewAtom(ctx, key)
        defer { JS_FreeAtom(ctx, atom) }
        
        let result = JS_HasProperty(ctx, holder, atom)
        if result < 0 {
            throw getException() ?? QuickJSError.unknownError
        }
        return result == 1
    }
    
    @discardableResult
    public func delete(_ path: JSPath, on root: JSRoot = .global) throws -> Bool {
        guard let (holder, key) = try resolveParent(path, from: root, allowMissing: true) else {
            return false
        }
        defer { JS_FreeValue(ctx, holder) }
        
        let atom = JS_NewAtom(ctx, key)
        defer { JS_FreeAtom(ctx, atom) }
        
        let result = JS_DeleteProperty(ctx, holder, atom, 0)
        if result < 0 {
            throw getException() ?? QuickJSError.unknownError
        }
        return result == 1
    }
    
    @discardableResult
    public func call(_ path: JSPath, args: [Any] = [], on root: JSRoot = .global) throws -> Any? {
        guard let (holder, key) = try resolveParent(path, from: root, allowMissing: false) else {
            throw QuickJSError.functionNotFound(describe(root: root, path: path))
        }
        defer { JS_FreeValue(ctx, holder) }
        
        let function = key.withCString { JS_GetPropertyStr(ctx, holder, $0) }
        if JS_IsException(function) {
            throw getException() ?? QuickJSError.unknownError
        }
        defer { JS_FreeValue(ctx, function) }
        
        guard !JS_IsUndefined(function), !JS_IsNull(function), JS_IsFunction(ctx, function) else {
            throw QuickJSError.functionNotFound(describe(root: root, path: path))
        }
        
        var jsArgs = args.map { Optional($0).toJSValue(ctx: ctx) }
        defer {
            for arg in jsArgs {
                JS_FreeValue(ctx, arg)
            }
        }
        
        let result = jsArgs.withUnsafeMutableBufferPointer { argsPtr -> JSValue in
            JS_Call(ctx, function, holder, Int32(args.count), argsPtr.baseAddress)
        }
        defer { JS_FreeValue(ctx, result) }
        
        try executePendingJobs()
        
        if JS_IsException(result) {
            throw getException() ?? QuickJSError.unknownError
        }
        
        return result.convert(ctx: ctx)
    }
    
    public func asyncCall(_ path: JSPath, args: [Any] = [], on root: JSRoot = .global) async throws -> Any? {
        guard let (holder, key) = try resolveParent(path, from: root, allowMissing: false) else {
            throw QuickJSError.functionNotFound(describe(root: root, path: path))
        }
        defer { JS_FreeValue(ctx, holder) }
        
        let function = key.withCString { JS_GetPropertyStr(ctx, holder, $0) }
        if JS_IsException(function) {
            throw getException() ?? QuickJSError.unknownError
        }
        defer { JS_FreeValue(ctx, function) }
        
        guard !JS_IsUndefined(function), !JS_IsNull(function), JS_IsFunction(ctx, function) else {
            throw QuickJSError.functionNotFound(describe(root: root, path: path))
        }
        
        var jsArgs = args.map { Optional($0).toJSValue(ctx: ctx) }
        defer {
            for arg in jsArgs {
                JS_FreeValue(ctx, arg)
            }
        }
        
        let result = jsArgs.withUnsafeMutableBufferPointer { argsPtr -> JSValue in
            JS_Call(ctx, function, holder, Int32(args.count), argsPtr.baseAddress)
        }
        
        try executePendingJobs()
        
        if JS_IsException(result) {
            JS_FreeValue(ctx, result)
            throw getException() ?? QuickJSError.unknownError
        }
        
        guard JS_IsPromise(result) else {
            defer { JS_FreeValue(ctx, result) }
            return result.convert(ctx: ctx)
        }
        
        return try await waitForPromise(result)
    }
    
    /// 等待 Promise 完成并返回结果
    private func waitForPromise(_ promise: JSValue) async throws -> Any? {
        defer { JS_FreeValue(ctx, promise) }
        
        // 轮询 Promise 状态
        while true {
            // 执行 pending jobs
            try executePendingJobs()
            
            let state = JS_PromiseState(ctx, promise)
            
            switch state {
            case JS_PROMISE_PENDING:
                // 让出执行权，等待下一次检查
                try await Task.sleep(nanoseconds: 1_000_000) // 1ms
                continue
                
            case JS_PROMISE_FULFILLED:
                let resultValue = JS_PromiseResult(ctx, promise)
                defer { JS_FreeValue(ctx, resultValue) }
                return resultValue.convert(ctx: ctx)
                
            case JS_PROMISE_REJECTED:
                let errorValue = JS_PromiseResult(ctx, promise)
                defer { JS_FreeValue(ctx, errorValue) }
                
                if let errorStr = JS_ToCString(ctx, errorValue) {
                    var error = String(cString: errorStr)
                    JS_FreeCString(ctx, errorStr)
                    
                    // Add stack trace if available
                    let stackVal = JS_GetPropertyStr(ctx, errorValue, "stack")
                    defer { JS_FreeValue(ctx, stackVal) }
                    
                    if !JS_IsUndefined(stackVal) {
                        if let stackCStr = JS_ToCString(ctx, stackVal) {
                            let stack = String(cString: stackCStr)
                            error += "\nStack Trace:\n\(stack)"
                            JS_FreeCString(ctx, stackCStr)
                        }
                    }
                    
                    throw QuickJSError.jsException(error)
                } else {
                    throw QuickJSError.unknownError
                }
                
            default:
                throw QuickJSError.unknownError
            }
        }
    }
    /// 清理注册的函数和模块（在 deinit 中调用）
    func cleanupRegisteredFunctions() {
        let prefix = "\(engineId):"
        nativeFunctionRegistry = nativeFunctionRegistry.filter { !$0.key.hasPrefix(prefix) }
        nativeAsyncFunctionRegistry = nativeAsyncFunctionRegistry.filter { !$0.key.hasPrefix(prefix) }
        moduleCodeRegistry = moduleCodeRegistry.filter { !$0.key.hasPrefix(prefix) }
        moduleConfigRegistry = moduleConfigRegistry.filter { !$0.key.hasPrefix(prefix) }
        moduleResolverRegistry = moduleResolverRegistry.filter { !$0.key.hasPrefix(prefix) }
    }
}

public enum QuickJSError: Error, LocalizedError {
    case invalidPath
    case functionNotFound(String)
    case propertyNotFound(String)
    case notAnObject(String)
    case moduleNotFound(String)
    case moduleNotLoaded(String)
    case jsException(String)
    case evaluationFailed
    case unknownError
    
    public var errorDescription: String? {
        switch self {
        case .invalidPath:
            return "JavaScript path is invalid"
        case .functionNotFound(let name):
            return "JavaScript function '\(name)' not found"
        case .propertyNotFound(let name):
            return "JavaScript property '\(name)' not found"
        case .notAnObject(let name):
            return "JavaScript value at '\(name)' is not an object"
        case .moduleNotFound(let name):
            return "Module '\(name)' not found"
        case .moduleNotLoaded(let name):
            return "Module '\(name)' is not loaded"
        case .jsException(let message):
            return "JavaScript error: \(message)"
        case .evaluationFailed:
            return "JavaScript evaluation failed"
        case .unknownError:
            return "Unknown JavaScript error"
        }
    }
}
