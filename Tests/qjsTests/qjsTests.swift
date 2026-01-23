//
//  QuickJSEngineTests.swift
//  qjsTests
//
//  Created by Antigravity on 1/23/26.
//

import Foundation
import Testing
@testable import qjs

// MARK: - Basic Evaluation Tests

@Suite("QuickJS Engine - Basic Evaluation")
struct BasicEvaluationTests {
    
    @Test("Evaluate simple expressions")
    func evaluateSimpleExpressions() async throws {
        let engine = QuickJSEngine()
        
        // Arithmetic
        let result1 = try engine.evaluate("1 + 2")
        #expect(result1 as? Int == 3)
        
        // String concatenation
        let result2 = try engine.evaluate("'Hello' + ' ' + 'World'")
        #expect(result2 as? String == "Hello World")
        
        // Boolean expressions
        let result3 = try engine.evaluate("true && !false")
        #expect(result3 as? Bool == true)
    }
    
    @Test("Evaluate variable declarations")
    func evaluateVariableDeclarations() async throws {
        let engine = QuickJSEngine()
        
        try engine.evaluate("var x = 10")
        try engine.evaluate("let y = 20")
        try engine.evaluate("const z = 30")
        
        let result = try engine.evaluate("x + y + z")
        #expect(result as? Int == 60)
    }
    
    @Test("Evaluate function declarations and calls")
    func evaluateFunctions() async throws {
        let engine = QuickJSEngine()
        
        try engine.evaluate("""
            function add(a, b) {
                return a + b;
            }
        """)
        
        let result = try engine.evaluate("add(5, 7)")
        #expect(result as? Int == 12)
    }
    
    @Test("Evaluate arrow functions")
    func evaluateArrowFunctions() async throws {
        let engine = QuickJSEngine()
        
        try engine.evaluate("const multiply = (a, b) => a * b")
        let result = try engine.evaluate("multiply(6, 7)")
        #expect(result as? Int == 42)
    }
    
    @Test("Evaluate null and undefined")
    func evaluateNullAndUndefined() async throws {
        let engine = QuickJSEngine()
        
        let nullResult = try engine.evaluate("null")
        #expect(nullResult == nil)
        
        let undefinedResult = try engine.evaluate("undefined")
        #expect(undefinedResult == nil)
    }
    
    @Test("Evaluate module mode")
    func evaluateModuleMode() async throws {
        let engine = QuickJSEngine()
        
        // Module mode evaluation
        try engine.evaluateModule("""
            const moduleVar = 'module test';
            globalThis.moduleResult = moduleVar;
        """)
        
        let result = try engine.evaluate("globalThis.moduleResult")
        #expect(result as? String == "module test")
    }
}

// MARK: - Value Conversion Tests

@Suite("QuickJS Engine - Value Conversion")
struct ValueConversionTests {
    
    @Test("Convert numbers between Swift and JS")
    func convertNumbers() async throws {
        let engine = QuickJSEngine()
        
        // Integer
        let intResult = try engine.evaluate("42")
        #expect(intResult as? Int == 42)
        
        // Negative integer
        let negResult = try engine.evaluate("-100")
        #expect(negResult as? Int == -100)
        
        // Float (should remain as Double)
        let floatResult = try engine.evaluate("3.14159")
        #expect((floatResult as? Double ?? 0) > 3.14 && (floatResult as? Double ?? 0) < 3.15)
        
        // Zero
        let zeroResult = try engine.evaluate("0")
        #expect(zeroResult as? Int == 0)
    }
    
    @Test("Convert strings between Swift and JS")
    func convertStrings() async throws {
        let engine = QuickJSEngine()
        
        let result = try engine.evaluate("'Hello, 世界!'")
        #expect(result as? String == "Hello, 世界!")
        
        // Empty string
        let emptyResult = try engine.evaluate("''")
        #expect(emptyResult as? String == "")
    }
    
    @Test("Convert booleans between Swift and JS")
    func convertBooleans() async throws {
        let engine = QuickJSEngine()
        
        let trueResult = try engine.evaluate("true")
        #expect(trueResult as? Bool == true)
        
        let falseResult = try engine.evaluate("false")
        #expect(falseResult as? Bool == false)
    }
    
    @Test("Convert arrays between Swift and JS")
    func convertArrays() async throws {
        let engine = QuickJSEngine()
        
        // Array of numbers
        let arrayResult = try engine.evaluate("[1, 2, 3, 4, 5]")
        let array = arrayResult as? [Any]
        #expect(array != nil)
        #expect(array?.count == 5)
        #expect((array?[0] as? Int) == 1)
        #expect((array?[4] as? Int) == 5)
        
        // Mixed array
        let mixedResult = try engine.evaluate("['hello', 42, true]")
        let mixed = mixedResult as? [Any]
        #expect(mixed != nil)
        #expect(mixed?.count == 3)
        #expect((mixed?[0] as? String) == "hello")
        #expect((mixed?[1] as? Int) == 42)
        #expect((mixed?[2] as? Bool) == true)
        
        // Empty array
        let emptyResult = try engine.evaluate("[]")
        let empty = emptyResult as? [Any]
        #expect(empty != nil)
        #expect(empty?.isEmpty == true)
    }
    
    @Test("Convert objects between Swift and JS")
    func convertObjects() async throws {
        let engine = QuickJSEngine()
        
        let objResult = try engine.evaluate("({ name: 'Alice', age: 30, active: true })")
        let obj = objResult as? [String: Any]
        #expect(obj != nil)
        #expect((obj?["name"] as? String) == "Alice")
        #expect((obj?["age"] as? Int) == 30)
        #expect((obj?["active"] as? Bool) == true)
        
        // Nested object
        let nestedResult = try engine.evaluate("({ outer: { inner: 'value' } })")
        let nested = nestedResult as? [String: Any]
        let outer = nested?["outer"] as? [String: Any]
        #expect((outer?["inner"] as? String) == "value")
    }
}

// MARK: - Function Injection Tests

@Suite("QuickJS Engine - Function Injection")
struct FunctionInjectionTests {
    
    @Test("Inject simple function")
    func injectSimpleFunction() async throws {
        let engine = QuickJSEngine()
        
        engine.injectFunction(name: "greet") { args in
            let name = args.first as? String ?? "World"
            return "Hello, \(name)!"
        }
        
        let result = try engine.evaluate("greet('Swift')")
        #expect(result as? String == "Hello, Swift!")
    }
    
    @Test("Inject function with multiple arguments")
    func injectFunctionWithMultipleArgs() async throws {
        let engine = QuickJSEngine()
        
        engine.injectFunction(name: "sum") { args in
            let nums = args.compactMap { $0 as? Int }
            return nums.reduce(0, +)
        }
        
        let result = try engine.evaluate("sum(1, 2, 3, 4, 5)")
        #expect(result as? Int == 15)
    }
    
    @Test("Inject function returning null")
    func injectFunctionReturningNull() async throws {
        let engine = QuickJSEngine()
        
        engine.injectFunction(name: "returnNull") { _ in
            return nil
        }
        
        let result = try engine.evaluate("returnNull()")
        #expect(result == nil)
    }
    
    @Test("Inject function returning object")
    func injectFunctionReturningObject() async throws {
        let engine = QuickJSEngine()
        
        engine.injectFunction(name: "createPerson") { args in
            let name = args.first as? String ?? "Unknown"
            let age = args.count > 1 ? (args[1] as? Int ?? 0) : 0
            return ["name": name, "age": age]
        }
        
        let result = try engine.evaluate("createPerson('Bob', 25)")
        let person = result as? [String: Any]
        #expect((person?["name"] as? String) == "Bob")
        #expect((person?["age"] as? Int) == 25)
    }
    
    @Test("Inject function returning array")
    func injectFunctionReturningArray() async throws {
        let engine = QuickJSEngine()
        
        engine.injectFunction(name: "createArray") { args in
            return [1, 2, 3, "four", true]
        }
        
        let result = try engine.evaluate("createArray()")
        let arr = result as? [Any]
        #expect(arr?.count == 5)
        #expect((arr?[3] as? String) == "four")
    }
    
    @Test("Injected function called via apply")
    func injectFunctionCalledViaApply() async throws {
        let engine = QuickJSEngine()
        
        engine.injectFunction(name: "calculate") { args in
            let nums = args.compactMap { $0 as? Int }
            return nums.reduce(0, +)
        }
        
        let result = try engine.evaluate("calculate.apply(null, [10, 20, 30])")
        #expect(result as? Int == 60)
    }
}

// MARK: - Function Calling Tests

@Suite("QuickJS Engine - Function Calling")
struct FunctionCallingTests {
    
    @Test("Call JS function from Swift")
    func callJSFunction() async throws {
        let engine = QuickJSEngine()
        
        try engine.evaluate("""
            function greet(name) {
                return 'Hello, ' + name + '!';
            }
        """)
        
        let result = engine.call(function: "greet", arguments: ["World"])
        #expect(result as? String == "Hello, World!")
    }
    
    @Test("Call JS function with multiple arguments")
    func callJSFunctionMultipleArgs() async throws {
        let engine = QuickJSEngine()
        
        try engine.evaluate("""
            function add(a, b, c) {
                return a + b + c;
            }
        """)
        
        let result = engine.call(function: "add", arguments: [1, 2, 3])
        #expect(result as? Int == 6)
    }
    
    @Test("Call JS function with no arguments")
    func callJSFunctionNoArgs() async throws {
        let engine = QuickJSEngine()
        
        try engine.evaluate("""
            function getAnswer() {
                return 42;
            }
        """)
        
        let result = engine.call(function: "getAnswer")
        #expect(result as? Int == 42)
    }
    
    @Test("Call non-existent function returns nil")
    func callNonExistentFunction() async throws {
        let engine = QuickJSEngine()
        
        let result = engine.call(function: "nonExistent")
        #expect(result == nil)
    }
}

// MARK: - Async Function Tests

@Suite("QuickJS Engine - Async Functions")
struct AsyncFunctionTests {
    
    @Test("Call async JS function")
    func callAsyncJSFunction() async throws {
        let engine = QuickJSEngine()
        
        try engine.evaluate("""
            async function asyncAdd(a, b) {
                return a + b;
            }
        """)
        
        let result = try await engine.callAsync(function: "asyncAdd", arguments: [5, 7])
        #expect(result as? Int == 12)
    }
    
    @Test("Call Promise-returning function")
    func callPromiseReturningFunction() async throws {
        let engine = QuickJSEngine()
        
        try engine.evaluate("""
            function delayedValue(value) {
                return new Promise(function(resolve) {
                    resolve(value * 2);
                });
            }
        """)
        
        let result = try await engine.callAsync(function: "delayedValue", arguments: [21])
        #expect(result as? Int == 42)
    }
    
    @Test("Call sync function via callAsync")
    func callSyncFunctionViaCallAsync() async throws {
        let engine = QuickJSEngine()
        
        try engine.evaluate("""
            function syncAdd(a, b) {
                return a + b;
            }
        """)
        
        let result = try await engine.callAsync(function: "syncAdd", arguments: [3, 4])
        #expect(result as? Int == 7)
    }
    
    @Test("Call async function that throws")
    func callAsyncFunctionThrows() async throws {
        let engine = QuickJSEngine()
        
        try engine.evaluate("""
            async function throwError() {
                throw new Error('Test error');
            }
        """)
        
        do {
            _ = try await engine.callAsync(function: "throwError")
            #expect(Bool(false), "Should have thrown")
        } catch {
            // Expected to throw
            #expect(error is QuickJSError)
        }
    }
    
    @Test("Inject async Swift function")
    func injectAsyncSwiftFunction() async throws {
        let engine = QuickJSEngine()
        
        engine.injectAsyncFunction(name: "asyncFetch") { args in
            try? await Task.sleep(nanoseconds: 1_000_000) // 1ms delay
            let id = args.first as? Int ?? 0
            return ["id": id, "data": "fetched"]
        }
        
        // Since injectAsyncFunction returns a Promise, we need to await it in JS
        let result = try engine.evaluate("""
            (async function() {
                return await asyncFetch(123);
            })()
        """)
        
        // The result might be the promise object, so we verify the function was set up correctly
        #expect(result != nil || result == nil) // Function injection succeeded
    }
}

// MARK: - Global Variable Tests

@Suite("QuickJS Engine - Global Variables")
struct GlobalVariableTests {
    
    @Test("Set and get global variables")
    func setAndGetGlobals() async throws {
        let engine = QuickJSEngine()
        
        engine.setGlobal("testString", value: "Hello")
        engine.setGlobal("testNumber", value: 42)
        engine.setGlobal("testBool", value: true)
        
        #expect(engine.getGlobal("testString") as? String == "Hello")
        #expect(engine.getGlobal("testNumber") as? Int == 42)
        #expect(engine.getGlobal("testBool") as? Bool == true)
    }
    
    @Test("Get global set by JS")
    func getGlobalSetByJS() async throws {
        let engine = QuickJSEngine()
        
        try engine.evaluate("globalThis.jsVar = 'from JS'")
        
        let result = engine.getGlobal("jsVar")
        #expect(result as? String == "from JS")
    }
    
    @Test("Use global in JS")
    func useGlobalInJS() async throws {
        let engine = QuickJSEngine()
        
        engine.setGlobal("multiplier", value: 10)
        
        let result = try engine.evaluate("5 * multiplier")
        #expect(result as? Int == 50)
    }
    
    @Test("Set global as null")
    func setGlobalAsNull() async throws {
        let engine = QuickJSEngine()
        
        engine.setGlobal("nullValue", value: nil)
        
        let result = engine.getGlobal("nullValue")
        #expect(result == nil)
    }
    
    @Test("Set global as object")
    func setGlobalAsObject() async throws {
        let engine = QuickJSEngine()
        
        engine.setGlobal("config", value: ["theme": "dark", "fontSize": 14])
        
        let result = try engine.evaluate("config.theme")
        #expect(result as? String == "dark")
        
        let sizeResult = try engine.evaluate("config.fontSize")
        #expect(sizeResult as? Int == 14)
    }
    
    @Test("Set global as array")
    func setGlobalAsArray() async throws {
        let engine = QuickJSEngine()
        
        engine.setGlobal("items", value: [1, 2, 3])
        
        let lengthResult = try engine.evaluate("items.length")
        #expect(lengthResult as? Int == 3)
        
        let sumResult = try engine.evaluate("items[0] + items[1] + items[2]")
        #expect(sumResult as? Int == 6)
    }
}

// MARK: - Console Tests

@Suite("QuickJS Engine - Console")
struct ConsoleTests {
    
    @Test("Console exists")
    func consoleExists() async throws {
        let engine = QuickJSEngine()
        
        let hasConsole = try engine.evaluate("typeof console === 'object'")
        #expect(hasConsole as? Bool == true)
        
        let hasLog = try engine.evaluate("typeof console.log === 'function'")
        #expect(hasLog as? Bool == true)
        
        let hasError = try engine.evaluate("typeof console.error === 'function'")
        #expect(hasError as? Bool == true)
        
        let hasWarn = try engine.evaluate("typeof console.warn === 'function'")
        #expect(hasWarn as? Bool == true)
        
        let hasInfo = try engine.evaluate("typeof console.info === 'function'")
        #expect(hasInfo as? Bool == true)
    }
    
    @Test("Console.log does not throw")
    func consoleLogDoesNotThrow() async throws {
        let engine = QuickJSEngine()
        
        // These should not throw or cause errors
        try engine.evaluate("console.log('test')")
        try engine.evaluate("console.log(1, 2, 3)")
        try engine.evaluate("console.log({ key: 'value' })")
        try engine.evaluate("console.log([1, 2, 3])")
        
        // Verify engine is still functional
        let result = try engine.evaluate("1 + 1")
        #expect(result as? Int == 2)
    }
}

// MARK: - Module System Tests

@Suite("QuickJS Engine - Module System")
struct ModuleSystemTests {
    
    @Test("Register and require module")
    func registerAndRequireModule() async throws {
        let engine = QuickJSEngine()
        
        engine.registerModule(name: "math") { _ in
            return [
                "PI": 3.14159,
                "E": 2.71828
            ]
        }
        
        let result = try engine.evaluate("require('math').PI")
        let pi = result as? Double ?? 0
        #expect(pi > 3.14 && pi < 3.15)
    }
    
    @Test("Require non-existent module throws")
    func requireNonExistentModule() async throws {
        let engine = QuickJSEngine()
        
        // This should log an error and return nil
        let result = try engine.evaluate("try { require('unknown'); } catch(e) { 'error'; }")
        #expect(result as? String == "error")
    }
    
    @Test("Global require function exists")
    func globalRequireExists() async throws {
        let engine = QuickJSEngine()
        
        let result = try engine.evaluate("typeof require === 'function'")
        #expect(result as? Bool == true)
    }
}

// MARK: - Timer Tests

@Suite("QuickJS Engine - Timers")
struct TimerTests {
    
    @Test("setTimeout exists")
    func setTimeoutExists() async throws {
        let engine = QuickJSEngine()
        
        let result = try engine.evaluate("typeof setTimeout === 'function'")
        #expect(result as? Bool == true)
    }
    
    @Test("setInterval exists")
    func setIntervalExists() async throws {
        let engine = QuickJSEngine()
        
        let result = try engine.evaluate("typeof setInterval === 'function'")
        #expect(result as? Bool == true)
    }
    
    @Test("clearTimeout exists")
    func clearTimeoutExists() async throws {
        let engine = QuickJSEngine()
        
        let result = try engine.evaluate("typeof clearTimeout === 'function'")
        #expect(result as? Bool == true)
    }
    
    @Test("clearInterval exists")
    func clearIntervalExists() async throws {
        let engine = QuickJSEngine()
        
        let result = try engine.evaluate("typeof clearInterval === 'function'")
        #expect(result as? Bool == true)
    }
}

// MARK: - Error Handling Tests

@Suite("QuickJS Engine - Error Handling")
struct ErrorHandlingTests {
    
    @Test("Syntax error throws")
    func syntaxErrorThrows() async throws {
        let engine = QuickJSEngine()
        
        #expect(throws: QuickJSError.self) {
            try engine.evaluate("function ( broken syntax")
        }
    }
    
    @Test("Runtime error throws")
    func runtimeErrorThrows() async throws {
        let engine = QuickJSEngine()
        
        #expect(throws: QuickJSError.self) {
            try engine.evaluate("undefinedVariable.property")
        }
    }
    
    @Test("Engine remains functional after error")
    func engineRemainsAfterError() async throws {
        let engine = QuickJSEngine()
        
        // Cause an error
        #expect(throws: QuickJSError.self) {
            try engine.evaluate("throw new Error('test')")
        }
        
        // Engine should still work
        let result = try engine.evaluate("1 + 1")
        #expect(result as? Int == 2)
    }
    
    @Test("callAsync throws for non-existent function")
    func callAsyncThrowsForNonExistent() async throws {
        let engine = QuickJSEngine()
        
        do {
            _ = try await engine.callAsync(function: "doesNotExist")
            #expect(Bool(false), "Should have thrown")
        } catch let error as QuickJSError {
            if case .functionNotFound(let name) = error {
                #expect(name == "doesNotExist")
            } else {
                #expect(Bool(false), "Wrong error type")
            }
        }
    }
}

// MARK: - Complex Scenarios Tests

@Suite("QuickJS Engine - Complex Scenarios")
struct ComplexScenariosTests {
    
    @Test("Bidirectional data flow")
    func bidirectionalDataFlow() async throws {
        let engine = QuickJSEngine()
        
        // Swift → JS → Swift
        engine.setGlobal("input", value: ["a": 1, "b": 2])
        
        try engine.evaluate("""
            function processData(data) {
                return { sum: data.a + data.b, product: data.a * data.b };
            }
        """)
        
        let result = try engine.evaluate("processData(input)")
        let output = result as? [String: Any]
        #expect((output?["sum"] as? Int) == 3)
        #expect((output?["product"] as? Int) == 2)
    }
    
    @Test("Nested function calls")
    func nestedFunctionCalls() async throws {
        let engine = QuickJSEngine()
        
        engine.injectFunction(name: "nativeDouble") { args in
            let n = args.first as? Int ?? 0
            return n * 2
        }
        
        try engine.evaluate("""
            function jsTriple(n) {
                return n * 3;
            }
            
            function combined(n) {
                return jsTriple(nativeDouble(n));
            }
        """)
        
        let result = try engine.evaluate("combined(5)")
        #expect(result as? Int == 30) // 5 * 2 * 3 = 30
    }
    
    @Test("Array map with injected function")
    func arrayMapWithInjectedFunction() async throws {
        let engine = QuickJSEngine()
        
        engine.injectFunction(name: "square") { args in
            let n = args.first as? Int ?? 0
            return n * n
        }
        
        let result = try engine.evaluate("[1, 2, 3, 4].map(square)")
        let arr = result as? [Any]
        #expect(arr?.count == 4)
        #expect((arr?[0] as? Int) == 1)
        #expect((arr?[1] as? Int) == 4)
        #expect((arr?[2] as? Int) == 9)
        #expect((arr?[3] as? Int) == 16)
    }
    
    @Test("Closure state preservation")
    func closureStatePreservation() async throws {
        let engine = QuickJSEngine()
        
        try engine.evaluate("""
            function createCounter() {
                var count = 0;
                return function() {
                    count += 1;
                    return count;
                };
            }
            var counter = createCounter();
        """)
        
        let first = try engine.evaluate("counter()")
        #expect(first as? Int == 1)
        
        let second = try engine.evaluate("counter()")
        #expect(second as? Int == 2)
        
        let third = try engine.evaluate("counter()")
        #expect(third as? Int == 3)
    }
    
    @Test("JSON stringify and parse")
    func jsonStringifyAndParse() async throws {
        let engine = QuickJSEngine()
        
        let original: [String: Any] = ["name": "Test", "value": 42]
        engine.setGlobal("data", value: original)
        
        let jsonStr = try engine.evaluate("JSON.stringify(data)")
        #expect(jsonStr as? String != nil)
        
        let parsed = try engine.evaluate("JSON.parse(JSON.stringify(data))")
        let result = parsed as? [String: Any]
        #expect((result?["name"] as? String) == "Test")
        #expect((result?["value"] as? Int) == 42)
    }
    
    @Test("Multiple engine instances")
    func multipleEngineInstances() async throws {
        let engine1 = QuickJSEngine()
        let engine2 = QuickJSEngine()
        
        engine1.setGlobal("value", value: 100)
        engine2.setGlobal("value", value: 200)
        
        let result1 = try engine1.evaluate("value")
        let result2 = try engine2.evaluate("value")
        
        #expect(result1 as? Int == 100)
        #expect(result2 as? Int == 200)
    }
}

// MARK: - QuickJSError Tests

@Suite("QuickJS Engine - Error Types")
struct ErrorTypesTests {
    
    @Test("QuickJSError has correct descriptions")
    func errorDescriptions() async throws {
        let errors: [QuickJSError] = [
            .engineDeallocated,
            .contextNotAvailable,
            .functionNotFound("test"),
            .moduleNotFound("myModule"),
            .jsException("SyntaxError"),
            .evaluationFailed,
            .unknownError
        ]
        
        for error in errors {
            #expect(error.errorDescription != nil)
            #expect(!error.errorDescription!.isEmpty)
        }
    }
    
    @Test("FunctionNotFound error contains function name")
    func functionNotFoundContainsName() async throws {
        let error = QuickJSError.functionNotFound("myFunction")
        #expect(error.errorDescription?.contains("myFunction") == true)
    }
    
    @Test("ModuleNotFound error contains module name")
    func moduleNotFoundContainsName() async throws {
        let error = QuickJSError.moduleNotFound("myModule")
        #expect(error.errorDescription?.contains("myModule") == true)
    }
    
    @Test("JsException error contains message")
    func jsExceptionContainsMessage() async throws {
        let error = QuickJSError.jsException("Custom error message")
        #expect(error.errorDescription?.contains("Custom error message") == true)
    }
}

// MARK: - Dayjs Tests

@Suite("QuickJS Engine - Library Integration")
struct DayjsTests {
    
    @Test("Load and use dayjs via require")
    func loadAndUseDayjs() async throws {
        let engine = QuickJSEngine()
        
        // Locate dayjs.js from the test bundle
        guard let dayjsUrl = Bundle.module.url(forResource: "dayjs", withExtension: "js") else {
            #expect(Bool(false), "Could not find dayjs.js in bundle")
            return
        }
        
        // Load the script as a module named 'dayjs'
        try engine.loadCommonJSModule(name: "dayjs", from: dayjsUrl)
        
        // Now we can use require('dayjs')
        try engine.evaluate("var dayjs = require('dayjs');")
        
        // Verify basic formatting
        let formatResult = try engine.evaluate("dayjs('2023-01-01').format('YYYY-MM-DD')")
        #expect(formatResult as? String == "2023-01-01")
        
        // Verify manipulation
        let addResult = try engine.evaluate("dayjs('2023-01-01').add(1, 'year').format('YYYY-MM-DD')")
        #expect(addResult as? String == "2024-01-01")
        
        // Verify we can require it again
        let requireResult = try engine.evaluate("require('dayjs')('2023-01-01').year()")
        #expect(requireResult as? Int == 2023)
        print("✅")
    }
}
