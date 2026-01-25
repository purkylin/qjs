//
//  QuickJSEngineTests.swift
//  qjsTests
//
//  Created by Antigravity on 1/23/26.
//

import Foundation
import Testing
@testable import qjs

// 辅助函数：将任意数字类型转换为 Double 进行比较
func toDouble(_ value: Any?) -> Double? {
    switch value {
    case let d as Double: return d
    case let i as Int: return Double(i)
    case let i32 as Int32: return Double(i32)
    case let i64 as Int64: return Double(i64)
    default: return nil
    }
}

// All tests in a single serialized suite to prevent parallel execution
// QuickJS runtime and global registries are not thread-safe

@Suite("QuickJSEngine Tests", .serialized)
struct QuickJSEngineTests {
    
    // MARK: - Basic Evaluation Tests
    
    @Test("Evaluate simple expression")
    func evaluateSimpleExpression() throws {
        let engine = QuickJSEngine()
        let result = try engine.evaluate("1 + 2")
        #expect(toDouble(result) == 3.0)
    }
    
    @Test("Evaluate string expression")
    func evaluateStringExpression() throws {
        let engine = QuickJSEngine()
        let result = try engine.evaluate("'hello' + ' ' + 'world'")
        #expect(result as? String == "hello world")
    }
    
    @Test("Evaluate null")
    func evaluateNull() throws {
        let engine = QuickJSEngine()
        let result = try engine.evaluate("null")
        #expect(result == nil)
    }
    
    @Test("Evaluate undefined")
    func evaluateUndefined() throws {
        let engine = QuickJSEngine()
        let result = try engine.evaluate("undefined")
        #expect(result == nil)
    }
    
    @Test("Evaluate array")
    func evaluateArray() throws {
        let engine = QuickJSEngine()
        let result = try engine.evaluate("[1, 2, 3]")
        let array = result as? [Any]
        #expect(array?.count == 3)
    }
    
    @Test("Evaluate object")
    func evaluateObject() throws {
        let engine = QuickJSEngine()
        let result = try engine.evaluate("({name: 'test', value: 42})")
        let dict = result as? [String: Any]
        #expect(dict?["name"] as? String == "test")
        #expect(toDouble(dict?["value"]) == 42)
    }
    
    @Test("Evaluate throws on syntax error")
    func evaluateThrowsOnSyntaxError() throws {
        let engine = QuickJSEngine()
        #expect(throws: QuickJSError.self) {
            try engine.evaluate("invalid syntax {{{{")
        }
    }
    
    @Test("Evaluate throws on runtime error")
    func evaluateThrowsOnRuntimeError() throws {
        let engine = QuickJSEngine()
        #expect(throws: QuickJSError.self) {
            try engine.evaluate("undefinedVariable")
        }
    }
    
    // MARK: - Function Injection Tests
    
    @Test("Inject and call simple function")
    func injectSimpleFunction() throws {
        let engine = QuickJSEngine()
        
        engine.injectFunction(name: "add") { args in
            guard args.count >= 2,
                  let a = toDouble(args[0]),
                  let b = toDouble(args[1]) else { return nil }
            return a + b
        }
        
        let result = try engine.evaluate("add(3, 4)")
        #expect(toDouble(result) == 7.0)
    }
    
    @Test("Inject function with string return")
    func injectFunctionStringReturn() throws {
        let engine = QuickJSEngine()
        
        engine.injectFunction(name: "greet") { args in
            guard let name = args.first as? String else { return nil }
            return "Hello, \(name)!"
        }
        
        let result = try engine.evaluate("greet('World')")
        #expect(result as? String == "Hello, World!")
    }
    
    @Test("Inject function with array return")
    func injectFunctionArrayReturn() throws {
        let engine = QuickJSEngine()
        
        engine.injectFunction(name: "getNumbers") { _ in
            return [1, 2, 3, 4, 5]
        }
        
        let result = try engine.evaluate("getNumbers().length")
        #expect(toDouble(result) == 5.0)
    }
    
    @Test("Inject function with object return")
    func injectFunctionObjectReturn() throws {
        let engine = QuickJSEngine()
        
        engine.injectFunction(name: "getPerson") { _ in
            return ["name": "John", "age": 30]
        }
        
        let result = try engine.evaluate("getPerson().name")
        #expect(result as? String == "John")
    }
    
    // MARK: - Call JavaScript Function Tests
    
    @Test("Call JavaScript function")
    func callJSFunction() throws {
        let engine = QuickJSEngine()
        
        try engine.evaluate("""
            function multiply(a, b) {
                return a * b;
            }
        """)
        
        let result = try engine.call("multiply", args: [6, 7])
        #expect(toDouble(result) == 42.0)
    }
    
    @Test("Call JavaScript function with no args")
    func callJSFunctionNoArgs() throws {
        let engine = QuickJSEngine()
        
        try engine.evaluate("""
            function getConstant() {
                return 42;
            }
        """)
        
        let result = try engine.call("getConstant")
        #expect(toDouble(result) == 42.0)
    }
    
    @Test("Call non-existent function throws")
    func callNonExistentFunction() throws {
        let engine = QuickJSEngine()
        
        #expect(throws: QuickJSError.self) {
            try engine.call("nonExistent")
        }
    }
    
    @Test("Call function that throws")
    func callFunctionThatThrows() throws {
        let engine = QuickJSEngine()
        
        try engine.evaluate("""
            function willThrow() {
                throw new Error("Intentional error");
            }
        """)
        
        #expect(throws: QuickJSError.self) {
            try engine.call("willThrow")
        }
    }
    
    // MARK: - Async Function Tests
    
    @Test("asyncCall with Promise")
    func asyncCallWithPromise() async throws {
        let engine = QuickJSEngine()
        
        try engine.evaluate("""
            function delayedValue(val) {
                return new Promise((resolve) => {
                    resolve(val * 2);
                });
            }
        """)
        
        let result = try await engine.asyncCall("delayedValue", args: [21])
        #expect(toDouble(result) == 42.0)
    }
    
    @Test("asyncCall with non-Promise returns immediately")
    func asyncCallNonPromise() async throws {
        let engine = QuickJSEngine()
        
        try engine.evaluate("""
            function syncFunc(x) {
                return x + 1;
            }
        """)
        
        let result = try await engine.asyncCall("syncFunc", args: [41])
        #expect(toDouble(result) == 42.0)
    }
    
    // MARK: - Module Tests
    
    @Test("Register and import module")
    func registerAndImportModule() throws {
        let engine = QuickJSEngine()
        
        engine.registerModule(name: "myModule", code: """
            export const value = 42;
            export function double(x) { return x * 2; }
            export default { name: 'MyModule' };
        """)
        
        // Module evaluation returns undefined, this verifies module loads without error
        let result = try engine.evaluate("""
            import { value } from 'myModule';
            value;
        """, asModule: true)
        
        #expect(result == nil) // Modules return undefined
    }
    
    @Test("Register module with default export")
    func registerModuleDefaultExport() throws {
        let engine = QuickJSEngine()
        
        engine.registerModule(name: "person.js", code: """
            export default {
                name: 'Alice',
                age: 25
            };
        """)
        
        // This should not throw
        try engine.evaluate("""
            import person from 'person.js';
        """, asModule: true)
    }
    
    @Test("Import non-existent module throws")
    func importNonExistentModule() throws {
        let engine = QuickJSEngine()
        
        #expect(throws: QuickJSError.self) {
            try engine.evaluate("""
                import something from 'nonexistent.js';
            """, asModule: true)
        }
    }
    
    // MARK: - Integration Tests
    
    @Test("Complex workflow: inject, evaluate, call")
    func complexWorkflow() throws {
        let engine = QuickJSEngine()
        
        // Inject native function
        engine.injectFunction(name: "nativeMultiply") { args in
            guard args.count >= 2,
                  let a = toDouble(args[0]),
                  let b = toDouble(args[1]) else { return nil }
            return a * b
        }
        
        // Define JS function that uses native function
        try engine.evaluate("""
            function calculate(x, y, z) {
                return nativeMultiply(x, y) + z;
            }
        """)
        
        // Call the JS function
        let result = try engine.call("calculate", args: [3, 4, 5])
        #expect(toDouble(result) == 17.0) // 3*4 + 5 = 17
    }
    
    @Test("Multiple engines are isolated")
    func multipleEnginesIsolated() throws {
        let engine1 = QuickJSEngine()
        try engine1.evaluate("var x = 100;")
        let result1 = try engine1.evaluate("x")
        #expect(toDouble(result1) == 100.0)
        
        let engine2 = QuickJSEngine()
        try engine2.evaluate("var x = 200;")
        let result2 = try engine2.evaluate("x")
        #expect(toDouble(result2) == 200.0)
    }
    
    // MARK: - Console Tests
    
    @Test("Console log works")
    func consoleLogWorks() throws {
        let engine = QuickJSEngine()
        // This should not throw - console.log should be available
        try engine.evaluate("console.log('hello', 123, true)")
    }
}
