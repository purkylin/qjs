//
//  QuickJSEngine.swift
//  qjs
//
//  Created by Purkylin King on 1/23/26.
//

import Foundation
import QuickJS
import QuickJSModule
import SwiftSoup

public class QuickJSEngine {
    private let rt: OpaquePointer
    private let ctx: OpaquePointer

    public init() {
        self.rt = JS_NewRuntime()
        self.ctx = JS_NewContext(rt)
        
        setupModuleLoader()
        setupPolyfills()
    }
    
    deinit {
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
        setupCommonJSPolyfill()
        setupAxios()
//        setupCheerio()
    }
    
    // MARK: - CommonJS Support
    
    /// 注册 CommonJS 模块 (例如 CDN 离线文件)
    /// - Parameters:
    ///   - filename: Bundle 中的文件名 (例如 "dayjs.min.js")
    ///   - bundle: 所在的 Bundle，默认为 main
    public func registerCommonJSModule(_ filename: String, in bundle: Bundle = .main) throws {
        guard let url = bundle.url(forResource: filename, withExtension: nil, subdirectory: "js") else {
            throw QuickJSError.moduleNotFound(filename)
        }
        
        do {
            let code = try String(contentsOf: url, encoding: .utf8)
            
            // 推导模块名: "dayjs.min.js" -> "dayjs"
            var name = url.deletingPathExtension().lastPathComponent
            if name.hasSuffix(".min") {
                name = String(name.dropLast(4))
            }
            
            let key = "\(engineId):commonjs:\(name)"
            nativeCommonJSRegistry[key] = code
        } catch {
            print("❌ Failed to load CommonJS module code: \(error)")
        }
    }
    
    public func registerCommonJSModule(_ filename: String, code: String) throws {
        do {
            let key = "\(engineId):commonjs:\(filename)"
            nativeCommonJSRegistry[key] = code
        } catch {
            print("❌ Failed to load CommonJS module code: \(error)")
        }
    }
    
    private func setupCommonJSPolyfill() {
        // 注入加载函数
        injectFunction(name: "__native_load_commonjs_source__") { [weak self] args in
            guard let self = self, let name = args.first as? String else { return nil }
            let key = "\(self.engineId):commonjs:\(name)"
            return nativeCommonJSRegistry[key]
        }
        
        // Polyfill require and global module
        _ = try? evaluate("""
            (function() {
                // Ensure global module and exports exist for scripts running in global scope
                if (typeof globalThis.module === 'undefined') {
                    globalThis.module = { exports: {} };
                    globalThis.exports = globalThis.module.exports;
                }
            
                var modules = {};
                globalThis.require = function(id) {
                    if (modules[id]) return modules[id].exports;
                    
                    var code = __native_load_commonjs_source__(id);
                    if (!code) throw new Error("Module '" + id + "' not found");
                    
                    var module = { exports: {} };
                    modules[id] = module;
                    
                    var wrapper = "(function(exports, require, module) {\\n" + code + "\\n})";
                    wrapper += "\\n//# sourceURL=" + id + ".js";
                    
                    var factory = eval(wrapper);
                    factory(module.exports, globalThis.require, module);
                    
                    return module.exports;
                };
            })();
        """)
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
        setupModuleLoader()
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
    
    var code: String?
    
    // 1. 首先检查已注册的模块
    let moduleKey = "\(engineId):module:\(name)"
    if let registeredCode = moduleCodeRegistry[moduleKey] {
        code = registeredCode
    }
    // 2. 尝试从文件系统加载
    else if let basePath = moduleConfigRegistry["\(engineId):basePath"] {
        let baseURL = URL(fileURLWithPath: basePath)
        // 尝试多种文件扩展名
        let extensions = ["", ".js", ".mjs"]
        for ext in extensions {
            let fileURL = baseURL.appendingPathComponent(name + ext)
            if let fileCode = try? String(contentsOf: fileURL, encoding: .utf8) {
                code = fileCode
                break
            }
        }
    }
    // 3. 尝试从 Bundle 加载
    else {
        if let url = Bundle.main.url(forResource: name, withExtension: nil) ??
                    Bundle.main.url(forResource: name, withExtension: "js") {
            code = try? String(contentsOf: url, encoding: .utf8)
        }
    }
    
    guard let moduleCode = code else {
        // 返回 nil 会让 QuickJS 自动抛出 "could not load module" 错误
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
    public func evaluate(_ code: String, filename: String = "eval", asModule: Bool = false) throws -> Any? {
        let evalType = asModule ? (JS_EVAL_TYPE_MODULE | JS_EVAL_FLAG_COMPILE_ONLY) : JS_EVAL_TYPE_GLOBAL
        
        var result = code.withCString { codePtr in
            filename.withCString { filenamePtr in
                JS_Eval(ctx, codePtr, strlen(codePtr), filenamePtr, Int32(evalType))
            }
        }
        
        // 检查编译异常
        if JS_IsException(result) {
            let error = getException() ?? QuickJSError.evaluationFailed
            throw error
        }
        
        // 如果是模块，JS_Eval 只是编译，需要调用 JS_EvalFunction 来执行
        if asModule {
            // JS_EvalFunction 接管 result 的所有权
            result = JS_EvalFunction(ctx, result)
            
            // 检查执行异常
            if JS_IsException(result) {
                let error = getException() ?? QuickJSError.evaluationFailed
                // JS_FreeValue(ctx, result) handled by defer
                throw error
            }
        }
        
        defer {
            JS_FreeValue(ctx, result)
        }
        
        // 执行 pending jobs
        try executePendingJobs()
        
        // 检查执行后是否有待处理的异常
        if JS_HasException(ctx) {
            let error = getException() ?? QuickJSError.unknownError
            throw error
        }
        
        if asModule {
            return nil
        } else {
            let value = result.convert(ctx: ctx)
            return value
        }
    }
    
    @discardableResult
    public func evaluate(bundleFilename: String, asModule: Bool = false) throws -> Any? {
        guard let url = Bundle.main.url(forResource: bundleFilename, withExtension: nil, subdirectory: "js") else {
            fatalError("not found file")
        }
        
        let code = try String(contentsOf: url, encoding: .utf8)
        return try evaluate(code, filename: bundleFilename, asModule: asModule)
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
            
            print("❌ JS Error: \(error)\n\(stackMessage)")
            return QuickJSError.jsException(error) // Can include stack if we want
        }
        
        return nil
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
    
    func setupAxios() {
        injectAsyncFunction(name: "__native_axios_request__") { args in
            guard let config = args.first as? [String: Any],
                  let urlString = config["url"] as? String,
                  let url = URL(string: urlString) else {
                throw QuickJSError.jsException("Invalid URL")
            }
            
            let method = (config["method"] as? String)?.uppercased() ?? "GET"
            
            // Handle params
            var finalUrl = url
            if let params = config["params"] as? [String: Any],
               var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                var queryItems = components.queryItems ?? []
                for (key, value) in params {
                    queryItems.append(URLQueryItem(name: key, value: "\(value)"))
                }
                components.queryItems = queryItems
                if let u = components.url {
                    finalUrl = u
                }
            }
            
            var isJSON = false
            var request = URLRequest(url: finalUrl)
            request.httpMethod = method
            
            if let headers = config["headers"] as? [String: String] {
                for (k, v) in headers {
                    request.addValue(v, forHTTPHeaderField: k)
                }
            }
            
            // Handle body if present
            if let data = config["data"] {
                if let str = data as? String {
                    request.httpBody = str.data(using: .utf8)
                }
            }

            let (data, response) = try await URLSession.shared.data(for: request)
            
            guard let httpResponse = response as? HTTPURLResponse else {
                 throw QuickJSError.jsException("Invalid response")
            }
            
            let dataString = String(data: data, encoding: .utf8) ?? ""
            let contentType = httpResponse.value(forHTTPHeaderField: "Content-Type") ?? ""
            // Optional
            if contentType.contains("application/json") {
                isJSON = true
            }
            if let header = request.value(forHTTPHeaderField: "Accept"), header.contains("application/json") {
                isJSON = true
            }
            
            if dataString.trim().hasPrefix("{") {
                if let _ = try? JSONSerialization.jsonObject(with: data) {
                    isJSON = true
                }
            }
            
            let payload: Any = if isJSON {
                try JSONSerialization.jsonObject(with: data)
            } else {
                dataString
            }
            
            if httpResponse.statusCode < 200 || httpResponse.statusCode >= 400 {
                if dataString.contains("<html") {
                    if let soup = try? SwiftSoup.parse(dataString), let text = try? soup.body()?.text().trim() {
                        print("[warn]", text)
                        throw QuickJSError.accessFailed(String(text.prefix(200)))
                    }
                }
            }
            
            return [
                "status": httpResponse.statusCode,
                "statusText": HTTPURLResponse.localizedString(forStatusCode: httpResponse.statusCode),
                "data": payload,
                "headers": httpResponse.allHeaderFields
            ]
        }
        
        let axiosPolyfill = """
        var axios = function(config) {
            return __native_axios_request__(config);
        };
        
        axios.request = function(config) {
            return __native_axios_request__(config);
        };
        
        axios.get = function(url, config) {
            // print('axios.get called');
            return __native_axios_request__(Object.assign({}, config, { method: 'GET', url: url }));
        };
        
        axios.post = function(url, data, config) {
            return __native_axios_request__(Object.assign({}, config, { method: 'POST', url: url, data: data }));
        };
        
        axios.default = axios;
        
        module.exports = axios;
        """
        
        nativeCommonJSRegistry["\(engineId):commonjs:axios"] = axiosPolyfill
    }
    
    func setupCheerio() {
        // MARK: - Native Cheerio Implementation (SwiftSoup)
        
        // __native_cheerio_load__(html) -> docHandle
        injectFunction(name: "__native_cheerio_load__") { args in
            guard let html = args.first as? String else { return nil }
            do {
                let doc = try SwiftSoup.parse(html)
                let handle = UUID().uuidString
                cheerioDocuments[handle] = doc
                // fputs("Cheerio loaded doc: \(handle)\n", stderr)
                return handle
            } catch {
                print("Cheerio parse error: \(error)")
                return nil
            }
        }
        
        // __native_cheerio_select__(handle, selector) -> [elementHandle]
        injectFunction(name: "__native_cheerio_select__") { args in
            guard args.count >= 2,
                  let handle = args[0] as? String,
                  let selector = args[1] as? String else { return [] }
            
            var root: SwiftSoup.Element? = cheerioDocuments[handle]
            if root == nil {
                root = cheerioElements[handle]
            }
            
            guard let element = root else { return [] }
            
            do {
                let elements = try element.select(selector)
                var resultHandles: [String] = []
                for el in elements {
                    let elHandle = UUID().uuidString
                    cheerioElements[elHandle] = el
                    resultHandles.append(elHandle)
                }
                // fputs("Cheerio select '\(selector)' on \(handle) found \(resultHandles.count) elements\n", stderr)
                return resultHandles
            } catch {
                print("Cheerio select error: \(error)")
                return []
            }
        }
        
        // __native_cheerio_element_attr__(handle, key) -> String?
        injectFunction(name: "__native_cheerio_element_attr__") { args in
            guard args.count >= 2,
                  let handle = args[0] as? String,
                  let key = args[1] as? String,
                  let element = cheerioElements[handle] else { return nil }
            
            let val = try? element.attr(key)
            // print("attr(\(key)) -> \(val ?? "nil")")
            return val
        }
        
        // __native_cheerio_element_text__(handle) -> String
        injectFunction(name: "__native_cheerio_element_text__") { args in
             guard let handle = args.first as? String,
                   let element = cheerioElements[handle] else { return "" }
             return (try? element.text()) ?? ""
        }
        
        // __native_cheerio_element_data__(handle, key) -> Any?
        injectFunction(name: "__native_cheerio_element_data__") { args in
            guard args.count >= 2,
                  let handle = args[0] as? String,
                  let key = args[1] as? String,
                  let element = cheerioElements[handle] else { return nil }
            
            // Try data-key first
            if let val = try? element.attr("data-\(key)"), !val.isEmpty {
                 return val
            }
            // Fallback to exact key 
            let direct = try? element.attr(key)
            // fputs("data(\(key)) -> data-\(key): \( (try? element.attr("data-\(key)")) ?? "nil"), key: \(direct ?? "nil")\n", stderr)
            return direct
        }
        
        // __native_cheerio_element_find__(handle, selector) -> [elementHandle]
        // Actually select covers this if we treat handles uniformly
        
        // __native_cheerio_element_parent__(handle) -> String?
        injectFunction(name: "__native_cheerio_element_parent__") { args in
            guard let handle = args.first as? String,
                  let element = cheerioElements[handle] else { return nil }
            
            if let parent = element.parent() {
                let pHandle = UUID().uuidString
                cheerioElements[pHandle] = parent
                return pHandle
            }
            return nil
        }
        
        // __native_cheerio_element_children__(handle) -> [String]
        injectFunction(name: "__native_cheerio_element_children__") { args in
            guard let handle = args.first as? String,
                  let element = cheerioElements[handle] else { return [] }
            
            let children = element.children()
            var handles: [String] = []
            for child in children {
                let cHandle = UUID().uuidString
                cheerioElements[cHandle] = child
                handles.append(cHandle)
            }
            return handles
        }
        
        // __native_cheerio_element_next__(handle) -> String?
        injectFunction(name: "__native_cheerio_element_next__") { args in
            guard let handle = args.first as? String,
                  let element = cheerioElements[handle] else { return nil }
            
            if let next = try? element.nextElementSibling() {
                let nHandle = UUID().uuidString
                cheerioElements[nHandle] = next
                return nHandle
            }
            return nil
        }
        
        // __native_cheerio_element_prev__(handle) -> String?
        injectFunction(name: "__native_cheerio_element_prev__") { args in
            guard let handle = args.first as? String,
                  let element = cheerioElements[handle] else { return nil }
            
            if let prev = try? element.previousElementSibling() {
                let pHandle = UUID().uuidString
                cheerioElements[pHandle] = prev
                return pHandle
            }
            return nil
        }
        
        // __native_cheerio_element_siblings__(handle) -> [String]
        injectFunction(name: "__native_cheerio_element_siblings__") { args in
            guard let handle = args.first as? String,
                  let element = cheerioElements[handle] else { return [] }
            
            if let siblings = try? element.siblingElements() {
                var handles: [String] = []
                for sib in siblings {
                    let sHandle = UUID().uuidString
                    cheerioElements[sHandle] = sib
                    handles.append(sHandle)
                }
                return handles
            }
            return []
        }

        // __native_cheerio_element_tagName__(handle) -> String
        injectFunction(name: "__native_cheerio_element_tagName__") { args in
             guard let handle = args.first as? String,
                   let element = cheerioElements[handle] else { return "" }
             return element.tagName()
        }


        
        let cheerioPolyfill = """
        module.exports = {
            load: function(html) {
                var docHandle = __native_cheerio_load__(html);
                
                // The 'root' selector function
                var loadFn = function(selector, context) {
                    // context support
                    if (context && context.cheerioHandle) {
                         return $(context).find(selector);
                    }
                    
                    var handles = __native_cheerio_select__(docHandle, selector);
                    return createSelection(handles);
                };
                
                function createSelection(handles) {
                    // deduplicate handles if needed? For now just wrap.
                    // Real cheerio allows array-like access
                    var selection = handles.map(h => {
                         var obj = { cheerioHandle: h };
                         // Add implicit properties
                         Object.defineProperty(obj, 'tagName', {
                             get: function() { 
                                 return __native_cheerio_element_tagName__(this.cheerioHandle);
                             },
                             enumerable: true
                         });
                         // type/nodeType?
                         return obj;
                    });
                    
                    // Array-like properties
                    selection.length = handles.length;
                    
                    // --- Traversal ---
                    
                    selection.find = function(sel) {
                        var allHandles = [];
                        for (var i = 0; i < this.length; i++) {
                            var subHandles = __native_cheerio_select__(this[i].cheerioHandle, sel);
                            allHandles = allHandles.concat(subHandles);
                        }
                        return createSelection(allHandles);
                    };
                    
                    selection.parent = function() {
                        var newHandles = [];
                        var seen = {};
                        for (var i = 0; i < this.length; i++) {
                            var h = __native_cheerio_element_parent__(this[i].cheerioHandle);
                            if (h && !seen[h]) {
                                seen[h] = true;
                                newHandles.push(h);
                            }
                        }
                        return createSelection(newHandles);
                    };
                    
                    selection.children = function() {
                        var allHandles = [];
                        for (var i = 0; i < this.length; i++) {
                            var kids = __native_cheerio_element_children__(this[i].cheerioHandle);
                            allHandles = allHandles.concat(kids);
                        }
                        return createSelection(allHandles);
                    };
                    
                    selection.next = function() {
                        var newHandles = [];
                        for (var i = 0; i < this.length; i++) {
                            var h = __native_cheerio_element_next__(this[i].cheerioHandle);
                            if (h) newHandles.push(h);
                        }
                        return createSelection(newHandles);
                    };
                    
                    selection.prev = function() {
                        var newHandles = [];
                        for (var i = 0; i < this.length; i++) {
                            var h = __native_cheerio_element_prev__(this[i].cheerioHandle);
                            if (h) newHandles.push(h);
                        }
                        return createSelection(newHandles);
                    };
                    
                    selection.siblings = function() {
                        var allHandles = [];
                        for (var i = 0; i < this.length; i++) {
                            var sibs = __native_cheerio_element_siblings__(this[i].cheerioHandle);
                            allHandles = allHandles.concat(sibs);
                        }
                        return createSelection(allHandles);
                    };
                    
                    selection.first = function() {
                         return this.eq(0);
                    };
                    
                    selection.last = function() {
                         return this.eq(this.length - 1);
                    };
                    
                    selection.eq = function(index) {
                         if (index >= 0 && index < this.length) {
                             return createSelection([handles[index]]);
                         }
                         return createSelection([]);
                    };

                    selection.get = function(index) {
                         if (index === undefined) {
                             return handles; // logic divergence from real cheerio which returns nodes
                         }
                         if (index >= 0 && index < this.length) {
                             return this[index];
                         }
                         return undefined;
                    };
                    
                    // --- Manipulation / Access ---

                    selection.text = function() {
                        return this.map(el => __native_cheerio_element_text__(el.cheerioHandle)).join("");
                    };
                    
                    selection.attr = function(key) {
                        if (this.length === 0) return undefined;
                        return __native_cheerio_element_attr__(this[0].cheerioHandle, key);
                    };
                    
                    selection.data = function(key) {
                         if (this.length === 0) return undefined;
                         return __native_cheerio_element_data__(this[0].cheerioHandle, key);
                    };
                    
                    // --- Util ---

                    selection.each = function(callback) {
                         for (var i = 0; i < this.length; i++) {
                             // callback(index, element)
                             callback(i, this[i]); 
                         }
                         return this;
                    };
                    
                    selection.map = function(callback) {
                        var results = [];
                        for (var i = 0; i < this.length; i++) {
                            results.push(callback(this[i], i));
                        }
                        return results;
                    };
                    
                    return selection;
                }
                
                var $ = function(arg) {
                    if (typeof arg === 'string') {
                        return loadFn(arg);
                    }
                    if (arg && arg.cheerioHandle) {
                        return createSelection([arg.cheerioHandle]);
                    }
                    if (Array.isArray(arg)) {
                         var handles = arg.map(a => a.cheerioHandle).filter(h => h);
                         return createSelection(handles);
                    }
                    return createSelection([]);
                }
                
                return $;
            }
        };
        """
        nativeCommonJSRegistry["\(engineId):commonjs:cheerio"] = cheerioPolyfill
    }
}

// MARK: - Native Function Registry

/// 全局注册表，用于存储 Swift 函数闭包
/// Key 格式: "engineId:functionName"
nonisolated(unsafe) private var nativeFunctionRegistry: [String: ([Any]) -> Any?] = [:]
nonisolated(unsafe) private var nativeAsyncFunctionRegistry: [String: ([Any]) async throws -> Any?] = [:]
/// CommonJS 模块代码注册表 (key: "engineId:commonjs:moduleName" -> code)
nonisolated(unsafe) private var nativeCommonJSRegistry: [String: String] = [:]

// Mark: - SwiftSoup storage
nonisolated(unsafe) private var cheerioDocuments: [String: SwiftSoup.Document] = [:]
nonisolated(unsafe) private var cheerioElements: [String: SwiftSoup.Element] = [:]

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
    
    // MARK: - Call JavaScript Functions
    
    /// 解析属性路径，返回 (function, thisObject)
    /// 注意：返回的 JSValue 需要调用者释放
    private func resolveFunction(path: String) -> (JSValue, JSValue)? {
        let global = JS_GetGlobalObject(ctx)
        
        let components = path.split(separator: ".")
        if components.isEmpty {
            JS_FreeValue(ctx, global)
            return nil
        }
        
        var currentObj = global
        var parentObj = JS_DupValue(ctx, global) // Initial parent is global
        // Note: global is already retained by JS_GetGlobalObject
        
        for component in components {
            let propertyName = String(component)
            let nextObj = propertyName.withCString { JS_GetPropertyStr(ctx, currentObj, $0) }
            
            // Should release previous parent unless it's the very first global (which we handle)
            // Actually, we need to manage references carefully.
            
            // Release old parent
            JS_FreeValue(ctx, parentObj)
            
            // Current object becomes the new parent for the next step
            parentObj = currentObj
            
            // Next object becomes current
            currentObj = nextObj
            
            if JS_IsUndefined(currentObj) || JS_IsNull(currentObj) {
                JS_FreeValue(ctx, parentObj)
                JS_FreeValue(ctx, currentObj)
                return nil
            }
        }
        
        // At the end:
        // currentObj is the function
        // parentObj is the 'this' context (the object containing the function)
        
        // However, if path was just "test", parentObj is global, which is correct.
        
        return (currentObj, parentObj)
    }

    /// 调用 JavaScript 全局函数
    /// - Parameters:
    ///   - name: 函数名称 (支持点符号，如 "module.exports.test")
    ///   - args: 参数列表
    /// - Returns: 函数返回值（转换为 Swift 类型）
    @discardableResult
    public func call(_ name: String, args: [Any] = []) throws -> Any? {
        guard let (jsFunc, thisObj) = resolveFunction(path: name) else {
             throw QuickJSError.functionNotFound(name)
        }
        defer {
            JS_FreeValue(ctx, jsFunc)
            JS_FreeValue(ctx, thisObj)
        }
        
        guard JS_IsFunction(ctx, jsFunc) else {
            throw QuickJSError.functionNotFound(name)
        }
        
        // 转换参数
        var jsArgs = args.map { Optional($0).toJSValue(ctx: ctx) }
        defer {
            for arg in jsArgs {
                JS_FreeValue(ctx, arg)
            }
        }
        
        // 调用函数
        let result = jsArgs.withUnsafeMutableBufferPointer { argsPtr -> JSValue in
            JS_Call(ctx, jsFunc, thisObj, Int32(args.count), argsPtr.baseAddress)
        }
        defer { JS_FreeValue(ctx, result) }
        
        // 执行 pending jobs
        try executePendingJobs()
        
        // 检查异常
        if JS_IsException(result) {
            throw getException() ?? QuickJSError.unknownError
        }
        
        return result.convert(ctx: ctx)
    }
    
    /// 调用 JavaScript 全局函数（支持 Promise，异步等待结果）
    /// - Parameters:
    ///   - name: 函数名称 (支持点符号，如 "module.exports.test")
    ///   - args: 参数列表
    /// - Returns: Promise 解析后的值
    public func asyncCall(_ name: String, args: [Any] = []) async throws -> Any? {
        guard let (jsFunc, thisObj) = resolveFunction(path: name) else {
             throw QuickJSError.functionNotFound(name)
        }
        defer {
            JS_FreeValue(ctx, jsFunc)
            JS_FreeValue(ctx, thisObj)
        }
        
        guard JS_IsFunction(ctx, jsFunc) else {
            throw QuickJSError.functionNotFound(name)
        }
        
        // 转换参数
        var jsArgs = args.map { Optional($0).toJSValue(ctx: ctx) }
        defer {
            for arg in jsArgs {
                JS_FreeValue(ctx, arg)
            }
        }
        
        // 调用函数
        let result = jsArgs.withUnsafeMutableBufferPointer { argsPtr -> JSValue in
            JS_Call(ctx, jsFunc, thisObj, Int32(args.count), argsPtr.baseAddress)
        }
        
        // 执行 pending jobs
        try executePendingJobs()
        
        // 检查异常
        if JS_IsException(result) {
            JS_FreeValue(ctx, result)
            throw getException() ?? QuickJSError.unknownError
        }
        
        // 如果不是 Promise，直接返回结果
        guard JS_IsPromise(result) else {
            defer { JS_FreeValue(ctx, result) }
            return result.convert(ctx: ctx)
        }
        
        // 等待 Promise 完成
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
    
    // MARK: - CommonJS Evaluation
    
    /// 执行 CommonJS 风格的代码并返回 module.exports
    /// - Parameters:
    ///   - code: JavaScript 代码 (可以使用 module.exports = ...)
    ///   - filename: 虚拟文件名
    /// - Returns: module.exports 的值
    @discardableResult
    public func evaluateCommonJS(_ code: String, filename: String = "commonjs_eval") throws -> Any? {
        // 包装代码以捕获 exports
        let wrappedCode = """
        (function() {
            var module = { exports: {} };
            var exports = module.exports;
            var require = globalThis.require;
            
            (function(exports, require, module) {
                \(code)
            })(exports, require, module);
            
            return module.exports;
        })()
        """
        
        return try evaluate(wrappedCode, filename: filename)
    }
    
    /// 从 Bundle 加载并执行 CommonJS 模块，返回 exports
    /// - Parameters:
    ///   - filename: Bundle 中的文件名
    ///   - bundle: 所在 Bundle
    /// - Returns: module.exports 的值
    @discardableResult
    public func loadCommonJSModule(_ filename: String, in bundle: Bundle = .main) throws -> Any? {
        guard let url = bundle.url(forResource: filename, withExtension: nil) else {
            throw QuickJSError.moduleNotFound(filename)
        }
        
        let code = try String(contentsOf: url, encoding: .utf8)
        let name = url.lastPathComponent
        return try evaluateCommonJS(code, filename: name)
    }
    
    /// 清理注册的函数和模块（在 deinit 中调用）
    func cleanupRegisteredFunctions() {
        let prefix = "\(engineId):"
        nativeFunctionRegistry = nativeFunctionRegistry.filter { !$0.key.hasPrefix(prefix) }
        nativeAsyncFunctionRegistry = nativeAsyncFunctionRegistry.filter { !$0.key.hasPrefix(prefix) }
        moduleCodeRegistry = moduleCodeRegistry.filter { !$0.key.hasPrefix(prefix) }
        moduleConfigRegistry = moduleConfigRegistry.filter { !$0.key.hasPrefix(prefix) }
        nativeCommonJSRegistry = nativeCommonJSRegistry.filter { !$0.key.hasPrefix(prefix) }
        
        // Clean up Cheerio objects? 
        // Ideally we'd map them to engineId too, but for now assuming global cleanup or weak refs isn't easy with UUID strings.
        // Let's sweep all for now or just prefix keys if we wanted multi-engine safety. 
        // For simplicity in this task, we won't strictly scope Cheerio objects since they are just DOM trees in memory.
    }
}

public enum QuickJSError: Error, LocalizedError {
    case engineDeallocated
    case contextNotAvailable
    case functionNotFound(String)
    case moduleNotFound(String)
    case jsException(String)
    case evaluationFailed
    case accessFailed(String)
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
        case .accessFailed(let message):
            return message
        case .unknownError:
            return "Unknown JavaScript error"
        }
    }
}
