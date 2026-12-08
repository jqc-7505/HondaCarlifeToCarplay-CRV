import Foundation
import XCTest
@testable import LocalCarPlayCore

final class NowPlayingTests: XCTestCase {
    func group(_ id:UInt16,_ parameters:[IAP2Parameter]) throws -> IAP2Parameter {
        IAP2Parameter(id:id,value:try parameters.reduce(into:Data()){$0.append(try $1.encoded())})
    }
    func string(_ id:UInt16,_ text:String)->IAP2Parameter{ IAP2Parameter(id:id,value:Data(text.utf8)+Data([0])) }
    func testPartialUpdatesAndTrackChanges() throws {
        var s=IAP2NowPlayingState()
        try s.apply([try group(0,[IAP2Parameter(id:0,value:Data(repeating:1,count:8)),string(1,"title"),string(12,"artist"),string(6,"album")])])
        try s.apply([try group(1,[IAP2Parameter(id:1,value:Data([0,0,3,232])),string(7,"Player")])])
        XCTAssertEqual(s.title,"title");XCTAssertEqual(s.artist,"artist");XCTAssertEqual(s.elapsedMS,1000);XCTAssertEqual(s.app,"Player")
        try s.apply([try group(0,[IAP2Parameter(id:0,value:Data(repeating:2,count:8)),string(1,"next")])])
        XCTAssertEqual(s.title,"next");XCTAssertEqual(s.artist,"");XCTAssertEqual(s.album,"");XCTAssertEqual(s.elapsedMS,0)
    }
    func testMalformedUpdateIsAtomicAndUnknownFieldsDoNotInventLyrics() throws {
        var s=IAP2NowPlayingState();try s.apply([try group(0,[string(1,"actual title")])]);let before=s
        XCTAssertThrowsError(try s.apply([try group(0,[string(1,"bad"),IAP2Parameter(id:4,value:Data([1]))])]))
        XCTAssertEqual(s,before)
        try s.apply([try group(0,[string(99,"not a known lyric field")])]);XCTAssertEqual(s.title,"actual title")
        XCTAssertEqual(try IAP2NowPlayingState.subscription().id,0x5000)
    }
}
