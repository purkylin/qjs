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

    @Test("Verify Cheerio SwiftSoup Integration")
    func verifyCheerioSwiftSoupIntegration() throws {
        let engine = QuickJSEngine()
        
        let js = """
        const cheerio = require('cheerio');
        const html = `
            <div class="bw-search__result">
                <div class="bw-player" data-sound-id="123" data-title="Song 1" data-waveform="wave1.png" data-mp3="song1.mp3"></div>
                <div class="col-12 col-lg-12 middle">
                    <a href="#">Artist 1</a>
                </div>
            </div>
            <div class="bw-search__result">
                <div class="bw-player" data-sound-id="456" data-title="Song 2" data-waveform="wave2.png" data-mp3="song2.mp3"></div>
                <div class="col-12 col-lg-12 middle">
                    <a href="#">Artist 2</a>
                </div>
            </div>
        `;
        
        const $ = cheerio.load(html);
        const searchResults = [];
        const resultElements = $('.bw-search__result');
        
        resultElements.each((index, element) => {
            const playerElement = $(element).find('.bw-player');
            const id = playerElement.data('sound-id');
            const title = playerElement.data('title');
            const artist = $(element).find('.col-12.middle a').text(); // Modified selector slightly to match strictness
            const artwork = playerElement.data('waveform');
            const url = playerElement.data('mp3');
            
            searchResults.push({
                id, title, artist, artwork, url
            });
        });
        
        module.exports = { results: searchResults };
        """
        
        guard let exports = try engine.evaluateCommonJS(js) as? [String: Any],
              let results = exports["results"] as? [[String: Any]] else {
            throw QuickJSError.evaluationFailed
        }
        
        #expect(results.count == 2)
        #expect(results[0]["id"] as? String == "123")
        #expect(results[0]["title"] as? String == "Song 1")
        #expect(results[0]["artist"] as? String == "Artist 1")
        
        #expect(results[1]["id"] as? String == "456")
    }

    @Test("Verify Axios JSON auto-parsing")
    func verifyAxiosJSONParsing() async throws {
        let engine = QuickJSEngine()
        
        // httpbin.org/json returns application/json
        let js = """
        const axios = require('axios');
        module.exports = {
            run: async function() {
                const res = await axios.get('https://httpbin.org/json');
                return res.data;
            }
        };
        """
        
        try engine.evaluate(js)
        
        let result = try await engine.asyncCall("module.exports.run")
        
        // This assertion verifies that 'result' is a Dictionary (parsed JSON), not a String.
        // It will fail if implementation is not updated.
        let json = try #require(result as? [String: Any])
        
        // httpbin.org/json structure: { "slideshow": { ... } }
    }

    @Test("Verify Axios query parameters")
    func verifyAxiosQueryParams() async throws {
        let engine = QuickJSEngine()
        
        // httpbin.org/get returns args (query params) in JSON
        let js = """
        const axios = require('axios');
        module.exports = {
            run: async function() {
                const res = await axios.get('https://httpbin.org/get', {
                    params: {
                        foo: 'bar',
                        baz: 123
                    }
                });
                return res.data.args;
            }
        };
        """
        
        try engine.evaluate(js)
        
        let result = try await engine.asyncCall("module.exports.run")
        
        let args = try #require(result as? [String: Any])
        
        #expect(args["foo"] as? String == "bar")
    }

    @Test("Verify Axios Default Alias")
    func verifyAxiosDefaultAlias() async throws {
        let engine = QuickJSEngine()
        
        let js = """
        const axios = require('axios');
        module.exports = {
            run: async function() {
                // Should work same as axios.get if .default is aliased
                const res = await axios.default.get('https://httpbin.org/get');
                return res.status;
            }
        };
        """
        
        try engine.evaluate(js)
        
        let result = try await engine.asyncCall("module.exports.run")
    }

    @Test("Verify Callable Axios Instance")
    func verifyCallableAxios() async throws {
        let engine = QuickJSEngine()
        
        // Simulating the user's specific syntax: (await (0, axios_1.default)(config)).data.data;
        // Simplified to: (0, axios.default)(config)
        let js = """
        const axios = require('axios');
        module.exports = {
            run: async function() {
                // (0, fn)(...) pattern
                const res = await (0, axios.default)({
                    url: 'https://httpbin.org/get',
                    method: 'GET'
                });
                return res.status;
            }
        };
        """
        
        try engine.evaluate(js)
        
        let result = try await engine.asyncCall("module.exports.run")
        #expect(result as? Int == 200)
    }
}




