import Foundation
@testable import CarLifeKit

enum NalTests {
    private static func avcc(_ units: [[UInt8]]) -> Data {
        var out = Data()
        for unit in units {
            out += [UInt8(unit.count >> 24), UInt8(unit.count >> 16 & 0xff),
                    UInt8(unit.count >> 8 & 0xff), UInt8(unit.count & 0xff)]
            out += unit
        }
        return out
    }

    /// Appends an unsigned Exp-Golomb code to `bits`.
    private static func ue(_ value: Int, into bits: inout [Int]) {
        let code = value + 1
        let width = Int(log2(Double(code))) + 1
        bits += [Int](repeating: 0, count: width - 1)
        for shift in stride(from: width - 1, through: 0, by: -1) {
            bits.append((code >> shift) & 1)
        }
    }

    private static func sps(
        widthInMbsMinus1: Int,
        heightInMapUnitsMinus1: Int,
        cropping: (Int, Int, Int, Int)?
    ) -> [UInt8] {
        var bits: [Int] = [0, 1, 0, 0, 0, 0, 1, 0] // profile_idc 66
        bits += [Int](repeating: 0, count: 16) // constraint flags + level_idc
        ue(0, into: &bits) // seq_parameter_set_id
        ue(0, into: &bits) // log2_max_frame_num_minus4
        ue(2, into: &bits) // pic_order_cnt_type
        ue(1, into: &bits) // max_num_ref_frames
        bits.append(0) // gaps_in_frame_num_value_allowed_flag
        ue(widthInMbsMinus1, into: &bits)
        ue(heightInMapUnitsMinus1, into: &bits)
        bits.append(1) // frame_mbs_only_flag
        bits.append(1) // direct_8x8_inference_flag
        if let cropping {
            bits.append(1)
            ue(cropping.0, into: &bits)
            ue(cropping.1, into: &bits)
            ue(cropping.2, into: &bits)
            ue(cropping.3, into: &bits)
        } else {
            bits.append(0)
        }
        bits.append(0) // vui_parameters_present_flag
        while bits.count % 8 != 0 { bits.append(0) }
        var bytes: [UInt8] = [0x67]
        for index in stride(from: 0, to: bits.count, by: 8) {
            var value: UInt8 = 0
            for bit in 0..<8 { value = (value << 1) | UInt8(bits[index + bit]) }
            bytes.append(value)
        }
        return bytes
    }

    static func run() {
        Harness.test("avcc units split by length prefix") {
            let data = avcc([[0x67, 0x01], [0x68, 0x02], [0x65, 0x03]])
            let units = try CarLifeNal.avccUnits(data)
            Harness.equal(units.count, 3)
            Harness.equal(units[0], Data([0x67, 0x01]))
            Harness.equal(units[2], Data([0x65, 0x03]))
        }

        Harness.test("avcc to annex b uses four byte start codes") {
            let annex = try CarLifeNal.avccToAnnexB(avcc([[0x67, 0x01], [0x65, 0x02]]))
            Harness.equal(Array(annex.prefix(4)), [0, 0, 0, 1])
            Harness.equal(Array(annex[6..<10]), [0, 0, 0, 1])
        }

        Harness.test("truncated length prefix throws") {
            Harness.throwsError({ _ = try CarLifeNal.avccUnits(Data([0x00, 0x00, 0x01])) },
                               "three length bytes are truncated")
        }

        Harness.test("length beyond the buffer throws") {
            Harness.throwsError(
                { _ = try CarLifeNal.avccUnits(Data([0x00, 0x00, 0x00, 0x10, 0x01])) },
                "a length of 16 with one byte present must be rejected"
            )
        }

        Harness.test("idr detection") {
            let units = try CarLifeNal.avccUnits(avcc([[0x67, 0x01], [0x68, 0x02], [0x65, 0x88]]))
            Harness.equal(CarLifeNal.containsIDR(units), true)
            let idr = CarLifeNal.fromFirstIDR(units)
            Harness.equal(idr.count, 1)
            Harness.equal(idr[0], Data([0x65, 0x88]))
        }

        Harness.test("non idr units report no keyframe") {
            let units = try CarLifeNal.avccUnits(avcc([[0x67, 0x01], [0x41, 0x02]]))
            Harness.equal(CarLifeNal.containsIDR(units), false)
            Harness.equal(CarLifeNal.fromFirstIDR(units).isEmpty, true)
        }

        Harness.test("sps size without cropping") {
            let size = try CarLifeNal.parseSpsSize(Data(sps(
                widthInMbsMinus1: 39, heightInMapUnitsMinus1: 29, cropping: nil
            )))
            Harness.equal(size.width, 640)
            Harness.equal(size.height, 480)
        }

        Harness.test("sps size with cropping") {
            let size = try CarLifeNal.parseSpsSize(Data(sps(
                widthInMbsMinus1: 40, heightInMapUnitsMinus1: 29, cropping: (0, 4, 0, 4)
            )))
            // 656 - 2*4 wide, 480 - 2*4 tall for 4:2:0.
            Harness.equal(size.width, 648)
            Harness.equal(size.height, 472)
        }

        Harness.test("sps rejects the wrong nal type") {
            Harness.throwsError(
                { _ = try CarLifeNal.parseSpsSize(Data([0x65, 0x01, 0x02, 0x03, 0x04])) },
                "nal type 5 is not an SPS"
            )
        }

        Harness.test("avcc parsing exposes parameter sets") {
            let spsBytes = sps(widthInMbsMinus1: 39, heightInMapUnitsMinus1: 29, cropping: nil)
            let pps: [UInt8] = [0x68, 0xce, 0x3c, 0x80]
            var avcC = Data([1, spsBytes[1], spsBytes[2], spsBytes[3], 0xff, 0xe1])
            avcC += [UInt8(spsBytes.count >> 8), UInt8(spsBytes.count & 0xff)]
            avcC += spsBytes
            avcC.append(1)
            avcC += [UInt8(pps.count >> 8), UInt8(pps.count & 0xff)]
            avcC += pps
            let parsed = try CarLifeNal.parameterSets(fromAvcC: avcC)
            Harness.equal(parsed.sps, [Data(spsBytes)])
            Harness.equal(parsed.pps, [Data(pps)])
            Harness.equal(parsed.width, 640)
            Harness.equal(parsed.height, 480)
        }

        Harness.test("avcc rejects a bad version") {
            Harness.throwsError(
                { _ = try CarLifeNal.parameterSets(fromAvcC: Data([2, 66, 0, 30, 0xff, 0xe1])) },
                "avcC version 2 is unsupported"
            )
        }
    }
}
