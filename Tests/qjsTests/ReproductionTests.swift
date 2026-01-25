//
//  ReproductionTest.swift
//  qjsTests
//
//  Created by Antigravity on 1/25/26.
//

import Testing
@testable import qjs

@Suite("Reproduction Tests", .serialized)
struct ReproductionTests {
    
    @Test("Verify module syntax error throws")
    func verifyModuleSyntaxError() throws {
        let engine = QuickJSEngine()
        #expect(throws: QuickJSError.self) {
             // 语法错误：缺少 from
             try engine.evaluate("import { foo } 'bar';", asModule: true)
        }
    }
    
    @Test("Verify module throws exception")
    func verifyModuleThrows() throws {
        let engine = QuickJSEngine()
        #expect(throws: QuickJSError.self) {
             try engine.evaluate("throw new Error('boom from module')", asModule: true)
        }
    }
    
    @Test("Verify module execution side effects")
    func verifyModuleExecution() throws {
        let engine = QuickJSEngine()
        try engine.evaluate("globalThis.moduleSideEffect = 123;", asModule: true)
        let result = try engine.evaluate("globalThis.moduleSideEffect")
        #expect(result as? Double == 123.0)
    }
    @Test("Verify plugin execution with correct syntax")
    func verifyPluginExecution() throws {
        let engine = QuickJSEngine()
        
        let js = """
        const axios = require("axios");
        const cheerio = require('cheerio');

        module.exports = {
            platform: "FreeSound",
            version: "0.0.0",
            cacheControl: "no-store",
            test: function() {
                return "test called";
            }
        };
        """
        
        try engine.evaluate(js)
    }

    @Test("Verify calling function with dot notation")
    func verifyDotNotationCall() throws {
        let engine = QuickJSEngine()
        
        // Setup module with nested function
        let js = """
        module.exports = {
            nested: {
                test: function() {
                    return "nested called";
                }
            }
        };
        """
        
        try engine.evaluate(js)
        
        let result = try engine.call("module.exports.nested.test")
        #expect(result as? String == "nested called")
    }

    @Test("Verify calling async function with dot notation")
    func verifyDotNotationAsyncCall() async throws {
        let engine = QuickJSEngine()
        
        let js = """
        module.exports = {
            nested: {
                testAsync: async function() {
                    return "nested async called";
                }
            }
        };
        """
        
        try engine.evaluate(js)
        
        let result = try await engine.asyncCall("module.exports.nested.testAsync")
    }

    @Test("Verify Cheerio iteration")
    func verifyCheerioIteration() throws {
        let engine = QuickJSEngine()
        
        let js = """
        const cheerio = require('cheerio');
        const html = '<div class="bw-search__result">One</div><div class="bw-search__result">Two</div>';
        const $ = cheerio.load(html);
        const results = $('.bw-search__result');
        
        var count = 0;
        results.each((index, element) => {
            count++;
        });
        
        module.exports = { count: count };
        """
        
        guard let exports = try engine.evaluateCommonJS(js) as? [String: Any],
              let count = exports["count"] as? Int else {
            throw QuickJSError.evaluationFailed
        }
        
    }

    @Test("Verify Cheerio complex attributes")
    func verifyCheerioComplexAttributes() throws {
        let engine = QuickJSEngine()
        
        let js = """
        const cheerio = require('cheerio');
        // Space around =, single quotes, dash in attribute name
        const html = '<div data-test="foo" class = \\'bar\\'>Content</div>';
        const $ = cheerio.load(html);
        const results = $('.bar');
        
        var found = false;
        results.each((index, element) => {
            found = true;
        });
        
        module.exports = { found: found };
        """
        
        guard let exports = try engine.evaluateCommonJS(js) as? [String: Any],
              let found = exports["found"] as? Bool else {
            throw QuickJSError.evaluationFailed
        }
        
        #expect(found == true)
    }
}

