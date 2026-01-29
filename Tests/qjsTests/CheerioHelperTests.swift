
import XCTest
@testable import qjs

final class CheerioHelperTests: XCTestCase {
    var engine: QuickJSEngine!

    override func setUp() {
        super.setUp()
        engine = QuickJSEngine()
    }
    
    func testTraversal() throws {
        let html = """
        <ul id="list" data-test="container">
            <li class="item a" id="1">Item 1</li>
            <li class="item b" id="2">Item 2</li>
            <li class="item c" id="3">Item 3</li>
        </ul>
        """
        
        // Setup shared script
        let script = """
        const cheerio = require('cheerio');
        const $ = cheerio.load(`\(html)`);
        
        function verify() {
            const list = $('#list');
            const b = $('.b');
            
            return {
                parentAttr: b.parent().attr('id'),
                childrenCount: list.children().length,
                childrenFirst: list.children().first().text(),
                childrenLast: list.children().last().text(),
                nextText: b.next().text(),
                prevText: b.prev().text(),
                siblingsCount: b.siblings().length,
                eq1Text: list.children().eq(1).text()
            };
        }
        
        verify();
        """
        
        let result = try engine.evaluate(script) as? [String: Any]
        
        XCTAssertNotNil(result, "Evaluation failed")
        XCTAssertEqual(result?["parentAttr"] as? String, "list")
        XCTAssertEqual(result?["childrenCount"] as? Int, 3) // actually engine might return Double for numbers
        XCTAssertEqual(result?["childrenFirst"] as? String, "Item 1")
        XCTAssertEqual(result?["childrenLast"] as? String, "Item 3")
        XCTAssertEqual(result?["nextText"] as? String, "Item 3")
        XCTAssertEqual(result?["prevText"] as? String, "Item 1")
        
        // Siblings of b are a and c (2 siblings)
        XCTAssertEqual(result?["siblingsCount"] as? Int, 2) 
        
        XCTAssertEqual(result?["eq1Text"] as? String, "Item 2")
    }
    
    func testTagNameLoop() throws {
        let html = """
        <div class="n-minelst">
            <h2>Group 1</h2>
            <div class="item">Item 1-1</div>
            <h2>Group 2</h2>
            <div class="item">Item 2-1</div>
        </div>
        """
        
        let script = """
        const cheerio = require('cheerio');
        const $ = cheerio.load(`\(html)`);
        
        function verify() {
            const children = $(".n-minelst").children();
            const groups = [];
            let currentGroup = {};
            
            // Loop logic from user
            for (let c of children) {
                // c is the element wrapper in our polyfill
                if (c.tagName == "h2") {
                    if (currentGroup.title) {
                        groups.push(currentGroup);
                    }
                    currentGroup = {};
                    currentGroup.title = $(c).text();
                    currentGroup.data = [];
                } else if (c.tagName == "div") {
                    if (currentGroup.data) {
                        currentGroup.data.push($(c).text());
                    }
                }
            }
            if (currentGroup.title) {
                groups.push(currentGroup);
            }
            
            return groups;
        }
        
        verify();
        """
        
        let result = try engine.evaluate(script) as? [[String: Any]]
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.count, 2)
        XCTAssertEqual(result?[0]["title"] as? String, "Group 1")
        XCTAssertEqual((result?[0]["data"] as? [String])?.first, "Item 1-1")
        XCTAssertEqual(result?[1]["title"] as? String, "Group 2")
    }
}
