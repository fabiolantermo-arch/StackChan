// Offline tests against the production RobotStore, using a fake network and vault.
import Foundation
import SwiftUI
import AVFAudio

final class BackendProtocol: URLProtocol {
    static var count = 0
    static var status = 200
    static var authHeaders: [String] = []
    static var requestPaths: [String] = []
    static var requestBodySizes: [Int] = []
    static var errorBody: String?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.count += 1
        Self.requestPaths.append(request.url!.path)
        Self.requestBodySizes.append(request.httpBody?.count ?? 0)
        Self.authHeaders.append(request.value(forHTTPHeaderField: "Authorization") ?? "")
        let body = Self.errorBody ?? (request.url!.path.contains("robot/status")
            ? "{\"connected\":true,\"hardwareVerified\":true,\"calibrated\":true,\"motion\":true,\"camera\":true}"
            : request.url!.path.contains("preferences")
            ? "{\"preferences\":{\"provider\":\"openai\",\"voice\":\"marin\"},\"voices\":{}}"
            : "{\"memories\":[]}")
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main struct ConnectionTests {
    @MainActor static func main() async {
        func videoChunk(_ id: UInt32, _ offset: Int, _ length: Int, _ sequence: UInt32) -> RobotMediaPacket {
            var body = Data(); for value in [id,UInt32(offset)] { body.append(contentsOf: [UInt8(value >> 24),UInt8((value >> 16) & 255),UInt8((value >> 8) & 255),UInt8(value & 255)]) }
            body.append(Data(repeating: 0x55, count: length))
            return RobotMediaPacket(kind: 4, sequence: sequence, width: 320, height: 240, payload: body)
        }
        var assembler = RobotVideoAssembler(), complete: RobotMediaPacket?
        for (index, offset) in stride(from: 0, to: 153600, by: 32768).enumerated() {
            let chunk = videoChunk(1, offset, min(32768,153600-offset), UInt32(index+1))
            complete = try! assembler.append(RobotMediaPacket.decode(chunk.encoded()), now: 1)
        }
        precondition(complete?.width == 320 && complete?.height == 240 && complete?.payload.count == 153600 && complete?.frameID == 1)
        do { _ = try assembler.append(videoChunk(1,0,32768,6),now: 1); preconditionFailure("Replayed camera frame accepted") } catch {}
        assembler.reset(); _ = try! assembler.append(videoChunk(1,0,32768,1),now: 1)
        precondition(try! assembler.append(videoChunk(1,32768,32768,2),now: 12) == nil)
        assembler.reset(); var hotspotFrame: RobotMediaPacket?
        for (index, offset) in stride(from: 0, to: 153600, by: 32768).enumerated() { hotspotFrame = try! assembler.append(videoChunk(3, offset, min(32768,153600-offset), UInt32(index+1)), now: 1 + Double(index)) }
        precondition(hotspotFrame?.payload.count == 153600, "A colour frame that takes 4 s on the iPhone hotspot still arrives")
        assembler.reset(); _ = try! assembler.append(videoChunk(2,0,32768,1),now: 1)
        do { _ = try assembler.append(videoChunk(2,65536,32768,2),now: 1); preconditionFailure("Missing chunk accepted") } catch {}
        print("PASS 320x240 camera reconstruction, frame replay, timeout and missing chunk validation")
        precondition(RobotFaceSource.allCases == [.robot,.phone])
        var followAssembler = RobotVideoAssembler(), smallFrame: RobotMediaPacket?
        for (index, offset) in [0, 32768].enumerated() {
            var body = Data(); for value in [UInt32(7), UInt32(offset)] { body.append(contentsOf: [UInt8(value >> 24),UInt8((value >> 16) & 255),UInt8((value >> 8) & 255),UInt8(value & 255)]) }
            body.append(Data(repeating: 0x22, count: min(32768, 38400 - offset)))
            smallFrame = try! followAssembler.append(RobotMediaPacket(kind: 4, sequence: UInt32(index + 1), width: 160, height: 120, payload: body), now: 1)
        }
        precondition(smallFrame?.width == 160 && smallFrame?.payload.count == 38400 && smallFrame?.frameID == 7)
        func greyChunk(_ id: UInt32, _ offset: Int, _ length: Int, _ sequence: UInt32, width: Int = 80, height: Int = 60) -> RobotMediaPacket {
            var body = Data(); for value in [id, UInt32(offset)] { body.append(contentsOf: [UInt8(value >> 24),UInt8((value >> 16) & 255),UInt8((value >> 8) & 255),UInt8(value & 255)]) }
            body.append(Data(repeating: 0x80, count: length))
            return RobotMediaPacket(kind: 6, sequence: sequence, width: width, height: height, payload: body)
        }
        var grey: RobotMediaPacket?
        _ = try! followAssembler.append(greyChunk(8, 0, 4096, 3), now: 2)
        grey = try! followAssembler.append(RobotMediaPacket.decode(greyChunk(8, 4096, 704, 4).encoded()), now: 2.1)
        precondition(grey?.kind == 7 && grey?.width == 80 && grey?.height == 60 && grey?.payload.count == 4800 && grey?.frameID == 8, "80x60 grey frame for following, frame number kept")
        precondition((try? grey!.encoded()) != nil, "A grey frame is a valid internal frame")
        do { _ = try greyChunk(9, 0, 4097, 5).encoded(); preconditionFailure("Grey piece over 4 KB accepted") } catch {}
        do { _ = try greyChunk(9, 4800, 1, 5).encoded(); preconditionFailure("Grey piece past the frame accepted") } catch {}
        do { _ = try greyChunk(9, 0, 10, 5, width: 161).encoded(); preconditionFailure("Grey frame wider than 160 accepted") } catch {}
        do { _ = try RobotMediaPacket(kind: 7, sequence: 1, width: 80, height: 60, payload: Data(count: 4799)).encoded(); preconditionFailure("Short grey frame accepted") } catch {}
        _ = try! followAssembler.append(greyChunk(10, 0, 4096, 6), now: 3)
        do { _ = try followAssembler.append(videoChunk(10, 4096, 2, 7), now: 3); preconditionFailure("Colour piece inside a grey frame accepted") } catch {}
        print("PASS 80x60 grey frames for face following: 4 KB pieces, kind 7 inside the app, sizes and mixing checked")
        let found = RobotFaceFollow.target(x: 0.1, y: 0.5, width: 0.3, height: 0.4)!
        precondition(found.x == 0.25 && found.y == 0.3, "centre with y from the top")
        precondition(RobotFaceFollow.target(x: 0.4, y: 0.4, width: 0.05, height: 0.05) == nil && RobotFaceFollow.target(x: .nan, y: 0, width: 0.2, height: 0.2) == nil)
        let follow = RobotFaceFollow.values(frameID: 7, x: 0.25, y: 0.3), json = try! JSONSerialization.data(withJSONObject: follow, options: .sortedKeys)
        let back = try! JSONSerialization.jsonObject(with: json) as! [String: Any], followText = String(data: json, encoding: .utf8)!
        precondition(followText.hasPrefix(#"{"frameId":7,"#) && back["x"] as? Double == 0.25 && back["y"] as? Double == 0.3, followText)
        print("PASS face following: 160x120 robot frames keep their number, face centre from the Vision box, relay track command")
        typealias Box = RobotFaceFollowMemory.Box
        var memory = RobotFaceFollowMemory()
        let whole = memory.seen(Box(x: 0.4, y: 0.3, width: 0.15, height: 0.24), at: 0)!
        precondition(abs(whole.x - 0.475) < 0.001 && abs(whole.y - 0.58) < 0.001, "A whole face: the centre of its box, y from the top")
        let half = memory.seen(Box(x: 0, y: 0.3, width: 0.05, height: 0.24), at: 0.4)!
        precondition(half.x == 0, "Half a face at the left edge (5% wide, once refused): accepted, its centre put back outside the frame, sent as the edge: \(half)")
        let rightCut = memory.seen(Box(x: 0.93, y: 0.3, width: 0.07, height: 0.24), at: 0.8)!
        precondition(abs(rightCut.x - 1) < 0.001, "Cut at the right edge: the hidden part counts, the head turns right: \(rightCut)")
        var fresh = RobotFaceFollowMemory()
        let guessed = fresh.seen(Box(x: 0, y: 0.3, width: 0.1, height: 0.3), at: 0)!
        precondition(abs(guessed.x - 0.004) < 0.002, "No whole face seen yet: its width guessed from the height (0.64 in an 80×60 frame): \(guessed)")
        var past = RobotFaceFollowMemory(); _ = past.seen(Box(x: 0.3, y: 0.3, width: 0.4, height: 0.5), at: 0)
        let beyond = past.seen(Box(x: -0.12, y: 0.3, width: 0.36, height: 0.5), at: 0.4)
        precondition(beyond != nil && abs(beyond!.x - 0.04) < 0.002, "Vision's box past the left edge is kept; its right edge and the width of the whole face seen before give the centre: \(String(describing: beyond))")
        precondition(past.seen(Box(x: 1.0, y: 0.3, width: 0.2, height: 0.2), at: 0.5) == nil, "A box wholly outside the frame is not a face in it")
        precondition(fresh.seen(Box(x: 0.5, y: 0.5, width: 0.04, height: 0.05), at: 0.1) == nil && fresh.seen(Box(x: .nan, y: 0, width: 0.2, height: 0.2), at: 0.2) == nil, "Too small or invalid: ignored")
        var upper = RobotFaceFollowMemory(); let top = upper.seen(Box(x: 0.45, y: 0.85, width: 0.12, height: 0.15), at: 0)
        precondition(top != nil && abs(top!.y - 0.056) < 0.002, "Cut at the top: aimed above the visible part (0.075), where the whole face is: \(String(describing: top))")
        // Leaving the frame: the head goes on the way the face went, then back (owner, 10 Nov 2026: «predici il movimento»).
        let near = Box(x: 0.05, y: 0.3, width: 0.12, height: 0.24)
        var leaving = RobotFaceFollowMemory()
        _ = leaving.seen(near, at: 0)
        precondition(leaving.missing(at: 0.3, frame: 10, free: false) == nil, "An answer is still travelling: no step is used up")
        let step = leaving.missing(at: 0.4, frame: 11)
        precondition(step != nil && step!.x == 0 && step!.y == 0.5, "Lost near the left edge: one step to the left, no higher and no lower: \(String(describing: step))")
        precondition(leaving.missing(at: 0.6, frame: 13) == nil, "Not again before the head has moved (0.8 s)")
        precondition(leaving.missing(at: 1.3, frame: 12) == nil, "Nor on the frame right after the step: it was taken before the head moved")
        precondition(leaving.missing(at: 1.3, frame: 13)?.x == 0, "A second step the same way")
        precondition(leaving.missing(at: 2.0, frame: 15) == nil, "Then 1.2 s for the head to get there")
        let back1 = leaving.missing(at: 2.6, frame: 16), early = leaving.missing(at: 3.0, frame: 18), back2 = leaving.missing(at: 3.9, frame: 19)
        precondition(back1?.x == 1 && back1?.y == 0.5 && early == nil && back2?.x == 1, "Still nobody: the two steps undone, the head goes back where it saw the face")
        precondition(leaving.missing(at: 6, frame: 30) == nil && leaving.missing(at: 20, frame: 90) == nil, "Then the head stays until someone is seen")
        let centred = Box(x: 0.42, y: 0.3, width: 0.15, height: 0.24)
        var middle = RobotFaceFollowMemory(); _ = middle.seen(centred, at: 0)
        precondition(middle.missing(at: 0.4, frame: 5) == nil && middle.missing(at: 2.9, frame: 9) == nil, "Lost in the middle of the frame (a blink, a hand): the head stays")
        let around = [middle.missing(at: 3.1, frame: 10), middle.missing(at: 3.5, frame: 12), middle.missing(at: 4.4, frame: 11), middle.missing(at: 4.4, frame: 13),
                      middle.missing(at: 5.7, frame: 16), middle.missing(at: 7.0, frame: 19), middle.missing(at: 9, frame: 25)].map { $0.map { "\($0.x)/\($0.y)" } ?? "-" }.joined(separator: " ")
        precondition(around == "0.0/0.5 - - 1.0/0.5 1.0/0.5 0.0/0.5 -", "Nobody for 3 s: one look around (a side, back, the other side, back), 1.2 s and a new frame apart, then the head stays: \(around)")
        let offCentre = Box(x: 0.6, y: 0.38, width: 0.15, height: 0.24)
        var leaning = RobotFaceFollowMemory(); _ = leaning.seen(offCentre, at: 0, small: true)
        precondition(leaning.missing(at: 0.4, frame: 3)?.x == 1, "A small image is cut around where the face was: a face right of its centre was going right, the head goes on that way")
        var wide = RobotFaceFollowMemory(); _ = wide.seen(offCentre, at: 0)
        precondition(wide.missing(at: 0.4, frame: 3) == nil, "The same place in a whole image says nothing: the head stays")
        var rising = RobotFaceFollowMemory(); _ = rising.seen(Box(x: 0.42, y: 0.6, width: 0.15, height: 0.24), at: 0, small: true)
        let upward = rising.missing(at: 0.4, frame: 3)
        precondition(upward?.x == 0.5 && upward?.y == 0, "Going up in a small image and gone (someone standing up): a step up, not sideways: \(String(describing: upward))")
        precondition(rising.missing(at: 1.3, frame: 5)?.y == 0 && rising.missing(at: 2.6, frame: 8)?.y == 1 && rising.missing(at: 3.9, frame: 11)?.y == 1 && rising.missing(at: 6, frame: 20) == nil, "A second step up, then both undone")
        var old = RobotFaceFollowMemory(); _ = old.seen(Box(x: 0.02, y: 0.3, width: 0.12, height: 0.24), at: 0)
        precondition(old.missing(at: 2, frame: 5) == nil, "Lost long ago (over 1.2 s): no step that way")
        precondition(old.missing(at: 3.2, frame: 8)?.x == 0, "After 3 s the look around, starting on the side where the face was")
        var again = RobotFaceFollowMemory(); _ = again.seen(near, at: 0)
        _ = again.missing(at: 0.4, frame: 1); _ = again.missing(at: 1.3, frame: 3); _ = again.seen(near, at: 1.6)
        precondition(again.missing(at: 2.0, frame: 5)?.x == 0 && again.missing(at: 2.9, frame: 7)?.x == 0, "Seen again: a new loss searches again from the start")
        var restarted = RobotFaceFollowMemory(); _ = restarted.seen(near, at: 0); _ = restarted.missing(at: 0.4, frame: 900)
        precondition(restarted.missing(at: 1.3, frame: 2)?.x == 0, "The robot's frame numbers started again: this is a new frame")
        var body = RobotFaceFollowMemory()
        let head = body.seenBody(Box(x: 0.3, y: 0.0, width: 0.4, height: 0.7), at: 0)!
        precondition(abs(head.x - 0.5) < 0.001 && abs(head.y - 0.44) < 0.001, "A person without a visible face: aim at the top of the body, where the head is: \(head)")
        precondition(body.seenBody(Box(x: 0.3, y: 0.3, width: 0.05, height: 0.05), at: 0.1) == nil, "A tiny body box is ignored")
        var start = RobotFaceFollowMemory()
        precondition(start.missing(at: 0, frame: 1) == nil && start.missing(at: 0.4, frame: 2) == nil, "Nobody yet: a moment to look first")
        precondition(start.missing(at: 0.7, frame: 3, free: false) == nil, "Not while an answer is travelling")
        let lookUp = start.missing(at: 0.7, frame: 3)
        precondition(lookUp?.x == 0.5 && lookUp?.y == 0, "Still nobody: the head looks up (someone sitting close is above the robot)")
        precondition(start.missing(at: 1.2, frame: 4) == nil && start.missing(at: 1.8, frame: 5)?.y == 0 && start.missing(at: 3, frame: 8) == nil, "Twice at most, 1 s apart")
        _ = start.seen(Box(x: 0.4, y: 0.1, width: 0.15, height: 0.24), at: 3.2)
        precondition(start.missing(at: 3.6, frame: 9) == nil, "Found: the usual rules from then on (lost in the middle: the head stays)")
        print("PASS face following memory: half faces at the edges, a face that left the frame (two steps its way, then back), a look around after 3 s, steps only when an answer can leave and on a new frame, a person from behind, looking up at the start")
        let right = RobotHeadJoystick.target(x: 1, y: -1), down = RobotHeadJoystick.target(x: -0.04, y: 1), far = RobotHeadJoystick.target(x: 5, y: .nan)
        precondition(right.yaw == 90 && right.pitch == -85 && down.yaw == -4 && down.pitch == 0 && far.yaw == 0 && far.pitch == 0, "90° sideways, 85° up, never down, whole degrees")
        precondition(RobotHeadJoystick.target(x: -0.55, y: -0.31) == (yaw: -50, pitch: -26))
        // «Seguimi con la fotocamera dell’iPhone»: where the phone sees the face is where the head goes.
        let centre = RobotPhoneFollow.aim(x: 0.4, y: 0.4, width: 0.2, height: 0.2, fieldOfView: 60), rightUp = RobotPhoneFollow.aim(x: 0.8, y: 0.8, width: 0.2, height: 0.2, fieldOfView: 60), low = RobotPhoneFollow.aim(x: 0, y: 0, width: 0.2, height: 0.2, fieldOfView: 60)
        precondition(centre! == (yaw: 0, pitch: 0), "A face in the middle: straight ahead")
        precondition(rightUp!.yaw > 15 && rightUp!.yaw < 25 && rightUp!.pitch < -20 && rightUp!.pitch > -30, "Right of the mirrored image: to the right; above the middle: up, by the camera's own angles")
        precondition(low!.yaw < -15 && low!.pitch == 0, "Left, and never below straight ahead")
        precondition(RobotPhoneFollow.aim(x: .nan, y: 0, width: 0.2, height: 0.2, fieldOfView: 60) == nil && RobotPhoneFollow.aim(x: 0, y: 0, width: 0, height: 0.2, fieldOfView: 60) == nil && RobotPhoneFollow.aim(x: 0, y: 0, width: 0.2, height: 0.2, fieldOfView: 5) == nil, "Nonsense gives no command")
        let side = RobotPhoneFollow.aim(x: 0.8, y: 0.8, width: 0.2, height: 0.2, fieldOfView: 60, landscape: true)
        precondition(side!.yaw > rightUp!.yaw && side!.pitch > rightUp!.pitch, "Phone on its side: the wide angle is the horizontal one (10 Nov 2026: with the phone lying down the head looked the wrong way)")
        let phoneLeaning = RobotPhoneFollow.aim(x: 0.4, y: 0.4, width: 0.2, height: 0.2, fieldOfView: 60, tilt: 25)
        precondition(phoneLeaning! == (yaw: 0, pitch: -25) && RobotPhoneFollow.aim(x: 0.4, y: 0.4, width: 0.2, height: 0.2, fieldOfView: 60, tilt: -10)! == (yaw: 0, pitch: 0) && RobotPhoneFollow.aim(x: 0.4, y: 0.4, width: 0.2, height: 0.2, fieldOfView: 60, tilt: 120) == nil, "A phone leaning back looks up by that much; never below straight ahead; nonsense gives no command")
        precondition(RobotPhoneFollow.start.yaw == 0 && RobotPhoneFollow.start.pitch < -20 && RobotPhoneFollow.start.pitch >= -RobotHeadJoystick.upLimit, "At the start the head looks up, where the owner's face usually is")
        precondition(RobotPhoneFollow.moved((yaw: 10, pitch: -5), from: nil) && !RobotPhoneFollow.moved((yaw: 11, pitch: -5), from: (yaw: 10, pitch: -5)) && RobotPhoneFollow.moved((yaw: 12, pitch: -5), from: (yaw: 10, pitch: -5)) && RobotPhoneFollow.moved((yaw: 10, pitch: -7), from: (yaw: 10, pitch: -5)), "Only changes of 2° or more are sent")
        precondition(RobotHeadJoystick.command(yaw: 30, pitch: -10) == ["yaw": 30, "pitch": -10] && RobotHeadJoystick.command(yaw: -90, pitch: 0) == ["yaw": -90, "pitch": 0], "The robot reverses its own yaw servo (MOD YAW_SERVO): the angles go as they are")
        print("PASS Test page joystick: real head up to 90° sideways and 85° up, never down")
        // The rover keys: the robot's own directions, a short move each (the robot stops by itself), a stop on release.
        let roverForward = RobotRoverKeys.command(.forward), roverStop = RobotRoverKeys.command(.stop)
        precondition(RobotRoverKeys.retries(.forward, refused: 0, moved: false) && RobotRoverKeys.retries(.forward, refused: 2, moved: false) && !RobotRoverKeys.retries(.forward, refused: 3, moved: false) && !RobotRoverKeys.retries(.forward, refused: 0, moved: true) && !RobotRoverKeys.retries(.back, refused: 0, moved: false), "«Avanti» refused at the very start is tried again a few times (head still, fresh reading); nothing else")
        precondition(roverForward["move"] as? String == "forward" && roverForward["ms"] as? Int == 500 && roverStop["move"] as? String == "stop" && roverStop["ms"] as? Int == 200, "Short moves, a stop within the relay's 200…1500 ms")
        precondition(RobotRoverKeys.Move.allCases.map(\.rawValue) == ["forward","back","left","right","turnLeft","turnRight","stop","gripOpen","gripHalf","gripClose"], "The same moves as the relay and the MOD")
        let gripOpen = RobotRoverKeys.command(.gripOpen), gripClose = RobotRoverKeys.command(.gripClose)
        precondition(gripOpen["move"] as? String == "gripOpen" && gripClose["move"] as? String == "gripClose" && gripOpen["ms"] as? Int == 200 && RobotRoverKeys.command(.gripHalf)["move"] as? String == "gripHalf" && RobotRoverKeys.once(.gripHalf) && RobotRoverKeys.once(.gripClose) && RobotRoverKeys.once(.stop) && !RobotRoverKeys.once(.forward), "The gripper: one command a tap, with the short time the relay asks for")
        precondition(RobotRoverKeys.label(.gripOpen) == "Apri pinza" && RobotRoverKeys.label(.gripHalf) == "Chiudi poco" && RobotRoverKeys.label(.gripClose) == "Chiudi tutto", "The gripper's keys")
        precondition(RobotRoverKeys.repeatMs < RobotRoverKeys.moveMs, "Held down, the next move arrives before the robot stops the last one")
        print("PASS rover keys: the robot's own directions, short moves repeated while held, a stop on release")
        // Hand gestures: which fingers are stretched (points as Vision gives them: 0…1, y up), then the gesture, once.
        typealias HP = RobotHandGesture.Point
        func hand(fingers: [Bool], thumb: HP, up: Double = 1) -> RobotHandGesture.Hand {
            // Wrist at the bottom (or at the top with up = −1), four fingers side by side; a bent finger's tip comes back toward the palm.
            let wy = up > 0 ? 0.2 : 0.8, y = { (d: Double) in wy + d * up }
            func tip(_ out: Bool) -> Double { y(out ? 0.6 : 0.22) }
            return RobotHandGesture.Hand(wrist: HP(x: 0.5, y: wy), thumbMP: HP(x: 0.42, y: y(0.22)), thumbIP: HP(x: (0.42 + thumb.x) / 2, y: (y(0.22) + thumb.y) / 2), thumbTip: thumb,
                indexMCP: HP(x: 0.44, y: y(0.3)), indexPIP: HP(x: 0.44, y: y(0.4)), indexTip: HP(x: 0.44, y: tip(fingers[0])),
                middleMCP: HP(x: 0.5, y: y(0.3)), middlePIP: HP(x: 0.5, y: y(0.4)), middleTip: HP(x: 0.5, y: tip(fingers[1])),
                ringPIP: HP(x: 0.55, y: y(0.4)), ringTip: HP(x: 0.55, y: tip(fingers[2])), littlePIP: HP(x: 0.6, y: y(0.38)), littleTip: HP(x: 0.6, y: tip(fingers[3])))
        }
        let tucked = HP(x: 0.45, y: 0.47)
        precondition(RobotHandGesture.shape(hand(fingers: [true, true, true, true], thumb: HP(x: 0.3, y: 0.5))) == .palm && RobotHandGesture.shape(hand(fingers: [true, true, true, true], thumb: tucked)) == .palm, "Four fingers stretched: an open hand, wherever the thumb is")
        precondition(RobotHandGesture.shape(hand(fingers: [true, true, false, false], thumb: tucked)) == .victory, "Index and middle only: two fingers")
        precondition(RobotHandGesture.shape(hand(fingers: [false, false, false, false], thumb: HP(x: 0.40, y: 0.72))) == .thumbsUp, "A fist with the thumb pointing up")
        precondition(RobotHandGesture.shape(hand(fingers: [false, false, false, false], thumb: HP(x: 0.40, y: 0.28), up: -1)) == .thumbsDown, "The same hand turned over: thumb down")
        precondition(RobotHandGesture.shape(hand(fingers: [false, false, false, false], thumb: tucked)) == nil && RobotHandGesture.shape(hand(fingers: [false, false, false, false], thumb: HP(x: 0.2, y: 0.44))) == nil, "A plain fist, or a thumb pointing sideways, is no gesture")
        precondition(RobotHandGesture.shape(hand(fingers: [true, false, false, false], thumb: tucked)) == nil && RobotHandGesture.shape(hand(fingers: [true, true, true, false], thumb: tucked)) == nil, "One finger or three: no gesture")
        var tiny = hand(fingers: [true, true, true, true], thumb: tucked); tiny.middleMCP = HP(x: 0.5, y: 0.21)
        precondition(RobotHandGesture.shape(tiny) == nil && RobotHandGesture.Kind.allCases.map(\.rawValue) == ["thumbsUp", "thumbsDown", "palm", "wave", "victory"], "Too small to tell; the same names as the relay and the MOD")
        // First try on the robot: the thumb down was not recognised. A thumb that leans (the forearm comes in from the side) still points down; one lying flat does not.
        precondition(RobotHandGesture.shape(hand(fingers: [false, false, false, false], thumb: HP(x: 0.30, y: 0.28), up: -1)) == .thumbsDown && RobotHandGesture.shape(hand(fingers: [false, false, false, false], thumb: HP(x: 0.30, y: 0.72))) == .thumbsUp, "A leaning thumb")
        precondition(RobotHandGesture.shape(hand(fingers: [false, false, false, false], thumb: HP(x: 0.18, y: 0.5), up: -1)) == nil, "A thumb lying sideways is neither")
        let fistDown = RobotHandGesture.reading(hand(fingers: [false, false, false, false], thumb: HP(x: 0.40, y: 0.28), up: -1)), open = RobotHandGesture.reading(hand(fingers: [true, true, true, true], thumb: tucked))
        precondition(fistDown.map(RobotHandGesture.describe) == "Vedo: nessun dito disteso, pollice in giù." && open.map(RobotHandGesture.describe) == "Vedo: indice, medio, anulare, mignolo, pollice chiuso.", "What the app says it sees of the hand")
        var watch = RobotGestureWatch()
        precondition(watch.feed(.thumbsUp, x: 0.5, at: 0) == nil && watch.feed(.thumbsUp, x: 0.5, at: 0.1) == nil && watch.feed(.thumbsUp, x: 0.5, at: 0.2) == .thumbsUp, "Three pictures in a row: said")
        precondition(watch.feed(.thumbsUp, x: 0.5, at: 0.3) == nil && watch.feed(.thumbsUp, x: 0.5, at: 1.0) == nil && watch.feed(.thumbsUp, x: 0.5, at: 2.9) == nil, "Once: nothing more for 3 s")
        precondition(watch.feed(.victory, x: 0.5, at: 3.3) == nil && watch.feed(.victory, x: 0.5, at: 3.4) == nil && watch.feed(nil, x: 0.5, at: 3.5) == nil && watch.feed(.victory, x: 0.5, at: 3.6) == nil && watch.feed(.victory, x: 0.5, at: 3.7) == nil && watch.feed(.victory, x: 0.5, at: 3.8) == .victory, "A picture without the gesture starts the count again")
        var still = RobotGestureWatch(), stops: [RobotHandGesture.Kind?] = []
        for i in 0...10 { stops.append(still.feed(.palm, x: 0.5 + (i % 2 == 0 ? 0.01 : -0.01), at: Double(i) * 0.1)) }
        precondition(stops.prefix(9).allSatisfy { $0 == nil } && stops[9] == .palm, "An open hand held still for nine tenths of a second: the Force")
        var nearer = RobotGestureWatch(), pushed: [RobotHandGesture.Kind?] = []
        for i in 0...10 { pushed.append(nearer.feed(.palm, x: 0.45 + Double(i) * 0.01, at: Double(i) * 0.1)) }
        precondition(pushed.contains(.palm), "An open hand coming nearer, drifting a little sideways (28 Nov 2026): the Force too")
        precondition(RobotGestureWatch.label(.palm) == "mano aperta: forza", "The app names it the Force")
        // The Force as Looi's (hand-gestures.ts): pushed (the hand grows 1.3 times within 0.8 s), or held near and still.
        var push = RobotGestureWatch(), pushedSeen: [RobotHandGesture.Kind] = []
        for (i, size) in [0.07, 0.075, 0.08, 0.09, 0.105, 0.12].enumerated() { if let kind = push.feed(.palm, x: 0.5, size: size, at: Double(i) * 0.1) { pushedSeen.append(kind) } }
        precondition(pushedSeen == [.palm], "An open hand pushed toward the robot: the Force at once, before nine tenths of a second")
        var holdWatch = RobotGestureWatch(), heldSeen: [RobotHandGesture.Kind] = []
        for i in 0...9 { if let kind = holdWatch.feed(.palm, x: 0.5 + (i % 2 == 0 ? 0.01 : -0.01), size: 0.18, at: Double(i) * 0.1) { heldSeen.append(kind) } }
        precondition(heldSeen == [.palm], "An open hand held still near the robot: the Force")
        var farWatch = RobotGestureWatch(), farSeen: [RobotHandGesture.Kind] = []
        for i in 0...20 { if let kind = farWatch.feed(.palm, x: 0.5, size: 0.06, at: Double(i) * 0.1) { farSeen.append(kind) } }
        precondition(farSeen.isEmpty, "An open hand held still far away (a raised hand across the room) is no Force")
        let palmHand = RobotHandGesture.Hand(wrist: .init(x: 0.5, y: 0.2), thumbMP: .init(x: 0.4, y: 0.3), thumbIP: .init(x: 0.35, y: 0.35), thumbTip: .init(x: 0.3, y: 0.4), indexMCP: .init(x: 0.45, y: 0.4), indexPIP: .init(x: 0.45, y: 0.5), indexTip: .init(x: 0.45, y: 0.6), middleMCP: .init(x: 0.5, y: 0.41), middlePIP: .init(x: 0.5, y: 0.52), middleTip: .init(x: 0.5, y: 0.63), ringPIP: .init(x: 0.55, y: 0.5), ringTip: .init(x: 0.55, y: 0.6), littlePIP: .init(x: 0.6, y: 0.48), littleTip: .init(x: 0.6, y: 0.56))
        precondition(abs((RobotHandGesture.size(palmHand) ?? 0) - 0.21 / (4.0 / 3.0)) < 0.001, "The hand's size: the palm's length in widths of the picture")
        var fistHand = palmHand; fistHand.indexTip = fistHand.indexPIP; fistHand.middleTip = fistHand.middlePIP; fistHand.ringTip = fistHand.ringPIP; fistHand.littleTip = fistHand.littlePIP
        precondition(RobotHandGesture.open(palmHand) == true && RobotHandGesture.open(fistHand) == false, "Open for the Force with two fingers out; a fist is not (the Force lets go)")
        precondition(still.feed(.palm, x: 0.5, at: 1.5) == nil && still.feed(.palm, x: 0.5, at: 2.5) == nil, "After a stop a short wait, then the count starts again")
        // First try on the robot: a wave was taken for a still hand. A wave with pictures where the moving hand is not found is still a wave.
        var blurred = RobotGestureWatch(), seenWave: [RobotHandGesture.Kind] = []
        for (i, x) in [0.3, nil, 0.42, 0.54, nil, 0.42, 0.3, nil, 0.42, 0.54].enumerated() { if let kind = blurred.feed(x == nil ? nil : .palm, x: x, at: Double(i) * 0.12) { seenWave.append(kind) } }
        precondition(seenWave == [.wave], "Blurred pictures in the middle of a wave do not end it, and it is not a stop")
        var held = RobotGestureWatch(), raisedHand: [RobotHandGesture.Kind] = []
        for (i, x) in [0.50, 0.50, 0.51, 0.50, 0.50, 0.60, 0.50, 0.40, 0.50, 0.60].enumerated() { if let kind = held.feed(.palm, x: x, at: Double(i) * 0.12) { raisedHand.append(kind) } }
        precondition(raisedHand == [.wave], "A hand that is raised, then waves before nine tenths of a second: the wave, no stop first")
        var waving = RobotGestureWatch(), hello: [RobotHandGesture.Kind] = []
        for (i, x) in [0.3, 0.38, 0.46, 0.54, 0.46, 0.38, 0.3, 0.38, 0.46, 0.54].enumerated() { if let kind = waving.feed(.palm, x: x, at: Double(i) * 0.1) { hello.append(kind) } }
        precondition(hello == [.wave] && RobotGestureWatch.turns([0.3, 0.5, 0.3, 0.5]) == 2 && RobotGestureWatch.turns([0.3, 0.33, 0.3, 0.33]) == 0, "An open hand going from side to side and back: a wave, not a stop")
        // Second try: «non riconosce bene il saluto». In a wave many pictures do not read as an open hand; the hand's place still does.
        var mixed = RobotGestureWatch(), mixedWave: [RobotHandGesture.Kind] = []
        let frames: [(RobotHandGesture.Shape?, Double)] = [(.palm, 0.30), (nil, 0.40), (.victory, 0.50), (.palm, 0.56), (nil, 0.46), (nil, 0.36), (.palm, 0.30), (nil, 0.40), (nil, 0.50)]
        for (i, frame) in frames.enumerated() { if let kind = mixed.feed(frame.0, x: frame.1, at: Double(i) * 0.12) { mixedWave.append(kind) } }
        precondition(mixedWave == [.wave], "Three open-hand pictures among blurred ones, the hand going across and back twice: a wave")
        var fist = RobotGestureWatch(), fistWave: [RobotHandGesture.Kind] = []
        for (i, x) in [0.30, 0.42, 0.54, 0.42, 0.30, 0.42, 0.54, 0.42, 0.30].enumerated() { if let kind = fist.feed(nil, x: x, at: Double(i) * 0.12) { fistWave.append(kind) } }
        precondition(fistWave.isEmpty, "A hand that is never open, moved from side to side, is no wave")
        // Third try (23 Nov 2026): few pictures while the head follows. One swing out and back, pictures 0.4-1.2 s apart: a wave.
        var sparse = RobotGestureWatch(), sparseWave: [RobotHandGesture.Kind] = []
        for (at, x) in [(0.0, 0.40), (0.4, 0.52), (1.6, 0.40)] { if let kind = sparse.feed(.palm, x: x, at: at) { sparseWave.append(kind) } }
        precondition(sparseWave == [.wave], "Three open-hand pictures, across and back once, with a gap of 1.2 s: a wave")
        var steady = RobotGestureWatch(), steadyKinds: [RobotHandGesture.Kind] = []
        for (at, x) in [(0.0, 0.50), (0.4, 0.52), (0.8, 0.50), (1.2, 0.51)] { if let kind = steady.feed(.palm, x: x, at: at) { steadyKinds.append(kind) } }
        precondition(!steadyKinds.contains(.wave), "An open hand that hardly moves is no wave")
        // Fourth try (23 Nov 2026): «continuo a vedere la mano aperta, ma non pollice su, pollice giù». An open hand raised, then closed to a thumb up while it moves a little: the thumb, not a wave.
        var raisedThumb = RobotGestureWatch(), thumbKinds: [RobotHandGesture.Kind] = []
        let thumbFrames: [(RobotHandGesture.Shape?, Double)] = [(.palm, 0.40), (.palm, 0.46), (.palm, 0.52), (nil, 0.50), (.thumbsUp, 0.44), (.thumbsUp, 0.40), (.thumbsUp, 0.41)]
        for (i, frame) in thumbFrames.enumerated() { if let kind = raisedThumb.feed(frame.0, x: frame.1, at: Double(i) * 0.25) { thumbKinds.append(kind) } }
        precondition(thumbKinds == [.thumbsUp], "An open hand that closes to a thumb, moving a little: the thumb, no wave first")
        var downThumb = RobotGestureWatch(), downKinds: [RobotHandGesture.Kind] = []
        for (i, frame) in [(RobotHandGesture.Shape?.some(.palm), 0.50), (.palm, 0.56), (.thumbsDown, 0.62), (.palm, 0.50), (.thumbsDown, 0.50), (.thumbsDown, 0.51), (.thumbsDown, 0.50)].enumerated() { if let kind = downThumb.feed(frame.0, x: frame.1, at: Double(i) * 0.25) { downKinds.append(kind) } }
        precondition(downKinds == [.thumbsDown], "A thumb down among open-hand pictures, back and forth: the thumb down")
        precondition(RobotHandGesture.upsideDown(.thumbsUp) == .thumbsDown && RobotHandGesture.upsideDown(.thumbsDown) == nil && RobotHandGesture.upsideDown(.palm) == nil && RobotHandGesture.upsideDown(.victory) == nil && RobotHandGesture.upsideDown(nil) == nil, "A picture read upside down: only a thumb up, as a thumb down")
        precondition(RobotHandGesture.thumbWay(upright: nil, uprightSure: 0, turned: .thumbsUp, turnedSure: 0.4) == .thumbsDown && RobotHandGesture.thumbWay(upright: .thumbsUp, uprightSure: 0.5, turned: .thumbsUp, turnedSure: 0.8) == .thumbsDown, "Upside down surer: a thumb down")
        precondition(RobotHandGesture.thumbWay(upright: .thumbsUp, uprightSure: 0.8, turned: .thumbsUp, turnedSure: 0.5) == .thumbsUp && RobotHandGesture.thumbWay(upright: .thumbsUp, uprightSure: 0.8, turned: nil, turnedSure: 0.9) == .thumbsUp && RobotHandGesture.thumbWay(upright: .palm, uprightSure: 0.3, turned: .thumbsUp, turnedSure: 0.9) == .palm, "Upright surer, or nothing upside down: what was read upright")
        precondition(RobotExploreKey.title(exploring: false) == "Esplora" && RobotExploreKey.title(exploring: true) == "Ferma esplorazione" && RobotExploreKey.command(exploring: false)["on"] as? Bool == true && RobotExploreKey.command(exploring: true)["on"] as? Bool == false && RobotExploreKey.note(exploring: false, rover: false).contains("Senza rover") && RobotExploreKey.note(exploring: true, rover: true).contains("gira"), "«Esplora» starts or stops as the robot says; without the rover it is carried by hand")
        precondition(RobotExploreKey.allowsGestures(enabled: true, exploring: false) && !RobotExploreKey.allowsGestures(enabled: true, exploring: true) && !RobotExploreKey.allowsGestures(enabled: false, exploring: false), "Exploration pauses gestures without changing the saved preference")
        let exploreStatus = try! JSONDecoder().decode(RobotLiveStatus.self, from: Data(#"{"connected":true,"hardwareVerified":true,"calibrated":true,"motion":true,"motionEnabled":true,"camera":true,"audio":true,"screen":true,"exploring":true,"rover":false}"#.utf8))
        precondition(exploreStatus.exploring == true && exploreStatus.rover == false, "The robot says whether it explores and whether the rover answers")
        precondition(RobotForceHand.shouldSend(following: true, ready: true, pending: 0, x: 0.3, since: 0.2) && !RobotForceHand.shouldSend(following: false, ready: true, pending: 0, x: 0.3, since: 1) && !RobotForceHand.shouldSend(following: true, ready: true, pending: 1, x: 0.3, since: 1) && !RobotForceHand.shouldSend(following: true, ready: true, pending: 0, x: 0.3, since: 0.1) && !RobotForceHand.shouldSend(following: true, ready: true, pending: 0, x: nil, since: 1) && !RobotForceHand.shouldSend(following: true, ready: true, pending: 0, x: 1.5, since: 1), "The hand's place goes to the robot only while the Force follows it, one at a time, not too often")
        var slow = RobotGestureWatch()
        precondition(slow.feed(.palm, x: 0.5, at: 0) == nil && slow.feed(.palm, x: 0.5, at: 1.5) == nil && slow.feed(.palm, x: 0.5, at: 3.0) == nil, "Pictures too far apart are not one gesture")
        print("PASS hand gestures: thumb up and down, open hand still or coming nearer = the Force, moving = wave, two fingers; each said once")
        // What else the app reads in the robot's video: a smile, the owner's face, a thing shown to the camera.
        let rest = RobotSight.Mouth(left: HP(x: 0.31, y: 0.30), right: HP(x: 0.69, y: 0.30), top: 0.33, bottom: 0.27)
        let grin = RobotSight.Mouth(left: HP(x: 0.26, y: 0.36), right: HP(x: 0.74, y: 0.36), top: 0.37, bottom: 0.25)
        precondition((RobotSight.smileScore(rest) ?? 9) < RobotSight.smileOff && (RobotSight.smileScore(grin) ?? 0) >= RobotSight.smileOn && RobotSight.smileScore(RobotSight.Mouth(left: HP(x: 0.5, y: 0.3), right: HP(x: 0.52, y: 0.3), top: 0.3, bottom: 0.3)) == nil, "A mouth at rest, a wide one with its corners up, and one too small to read")
        var mood = RobotSightWatch()
        precondition(mood.face(score: 0.6, at: 0) == nil && mood.face(score: 0.6, at: 0.2) == nil && mood.face(score: 0.6, at: 0.4) == nil && mood.face(score: 0.6, at: 0.6) == nil && mood.face(score: 0.6, at: 0.8) == .smile && mood.face(score: 0.6, at: 1.0) == nil && mood.face(score: 0.6, at: 5) == nil, "A smile held for five pictures, said once")
        var flicker = RobotSightWatch(); precondition((0..<12).allSatisfy { flicker.face(score: $0 % 3 == 2 ? 0.40 : 0.60, at: Double($0) * 0.2) == nil }, "A mouth that reads as a smile in two pictures out of three is not one")
        precondition(mood.face(score: 0.50, at: 5.2) == nil && mood.face(score: 0.30, at: 5.4) == nil, "Still smiling above 0.48, then not")
        var saidSerious: [Double] = []; for t in stride(from: 5.6, through: 90.0, by: 0.4) { if mood.face(score: 0.30, at: t) == .serious { saidSerious.append(t) } }
        precondition(saidSerious.count == 2 && saidSerious[0] >= 25 && saidSerious[0] < 26 && saidSerious[1] - saidSerious[0] >= 59, "No smile for 20 s: serious, and again only a minute later")
        precondition(mood.face(score: nil, at: 91) == nil && mood.face(score: 0.30, at: 92) == nil, "Nobody: the count starts again")
        precondition(RobotSight.isOwner(distances: [0.4, 0.5, 0.9, 1.1, 0.8]) && !RobotSight.isOwner(distances: [0.4, 0.9, 0.9, 1.1, 0.8]) && !RobotSight.isOwner(distances: []) && RobotSight.isOwner(distances: [0.3]), "The owner: near two of the saved pictures (or the only one saved)")
        var who = RobotSightWatch()
        precondition(who.person(owner: true, at: 0) == nil && who.person(owner: true, at: 1) == .person && who.person(owner: true, at: 2) == nil && who.person(owner: true, at: 200) == nil, "Greeted once while the face stays")
        precondition(who.person(owner: nil, at: 201) == nil && who.person(owner: nil, at: 240) == nil && who.person(owner: true, at: 241) == nil && who.person(owner: true, at: 242) == .person, "Away for half a minute and back: greeted again")
        var other = RobotSightWatch(), strange: [Double] = []; for t in stride(from: 0.0, through: 8.0, by: 1.0) { if other.person(owner: false, at: t) == .stranger { strange.append(t) } }
        precondition(strange == [4.0], "A face that is not the owner's for five pictures over four seconds: a stranger, once")
        var mixedFace = RobotSightWatch()
        precondition(mixedFace.person(owner: false, at: 0) == nil && mixedFace.person(owner: true, at: 1) == nil && mixedFace.person(owner: false, at: 2) == nil && mixedFace.person(owner: true, at: 3) == nil, "One picture each way decides nothing")
        precondition(RobotSight.name("  Ada ") == "Ada" && RobotSight.name("D'Angelo 3!") == "D'Angelo" && RobotSight.name("12 !") == nil && RobotSight.name(String(repeating: "a", count: 40))?.count == 20, "The name: letters, spaces and apostrophes, twenty at most")
        precondition(RobotSight.object([("computer_monitor", 0.9), ("mug", 0.7), ("cup", 0.6)]) == "una tazza" && RobotSight.object([("mug", 0.4)]) == nil && RobotSight.object([("computer_keyboard", 0.99)]) == nil, "Only things Robottino knows and is sure enough of; never what always stands on a desk")
        precondition(RobotSight.objects.values.allSatisfy { $0.count <= 24 && $0.allSatisfy { $0.isLetter || $0 == " " || $0 == "'" } } && RobotSight.Kind.allCases.map(\.rawValue) == ["person", "stranger", "smile", "serious", "object"], "Words the relay and the MOD take; the same kinds as theirs")
        var things = RobotSightWatch()
        precondition(things.object(label: "una tazza", at: 0) == nil && things.object(label: "una tazza", at: 1) == "una tazza" && things.object(label: "una tazza", at: 2) == nil && things.object(label: "una tazza", at: 3) == nil && things.object(label: "una mela", at: 4) == nil && things.object(label: "una mela", at: 5) == "una mela", "The same thing in two pictures running, said once")
        precondition(things.object(label: nil, at: 6) == nil && things.object(label: "una tazza", at: 60) == nil && things.object(label: "una tazza", at: 61) == nil && things.object(label: "una tazza", at: 130) == nil && things.object(label: "una tazza", at: 131) == "una tazza", "Not again for two minutes")
        print("PASS sight: a smile and a serious face, the owner and a stranger, things shown to the camera; each said once")
        // The iPhone helps the robot follow: the middle of the face, y from the top; one answer at a time, five a second, only when the head can move.
        let aimAt = RobotFollowHelp.target(minX: 0.1, minY: 0.6, width: 0.2, height: 0.3)
        precondition(abs((aimAt?.x ?? 9) - 0.2) < 1e-9 && abs((aimAt?.y ?? 9) - 0.25) < 1e-9 && RobotFollowHelp.target(minX: 0.5, minY: 0.5, width: 0.01, height: 0.3) == nil && RobotFollowHelp.target(minX: .nan, minY: 0, width: 0.2, height: 0.2) == nil, "Vision's box (y up) to the robot's place (y from the top)")
        precondition(RobotFollowHelp.shouldSend(enabled: true, ready: true, motion: true, pending: 0, frame: 7, since: 0.08) && RobotFollowHelp.shouldSend(enabled: true, ready: true, motion: true, pending: 1, frame: 7, since: 0.1), "A numbered frame, a moment since the last, at most one answer still on its way: send")
        precondition(![(false, true, true, 0, UInt32(7), 1.0), (true, false, true, 0, 7, 1.0), (true, true, false, 0, 7, 1.0), (true, true, true, 2, 7, 1.0), (true, true, true, 0, 0, 1.0), (true, true, true, 0, 7, 0.05)].contains { RobotFollowHelp.shouldSend(enabled: $0.0, ready: $0.1, motion: $0.2, pending: $0.3, frame: $0.4, since: $0.5) }, "Switched off, robot away, head still, two answers still on their way, a frame without a number, too soon: no")
        print("PASS follow help: the face's place for the robot, at most two answers on their way")
        // The link the app opens by itself: only in front, with a token, when no other page has its own; tries again a little later each time.
        precondition(RobotAutoLink.shouldConnect(enabled: true, active: true, hasToken: true, open: false, otherPages: 0, busy: false), "App in front, nothing else connected: connect")
        precondition(![(false, true, true, false, 0, false), (true, false, true, false, 0, false), (true, true, false, false, 0, false), (true, true, true, true, 0, false), (true, true, true, false, 1, false), (true, true, true, false, 0, true)].contains { RobotAutoLink.shouldConnect(enabled: $0.0, active: $0.1, hasToken: $0.2, open: $0.3, otherPages: $0.4, busy: $0.5) }, "Switched off, in the background, no token, already open, another page connected, a quick command going: no")
        precondition(RobotAutoLink.takesBack(after: nil) && RobotAutoLink.takesBack(after: "app_silent") && !RobotAutoLink.takesBack(after: "app_replaced"), "Taken by a newer app link: the shared link waits for the app to come back to the front")
        precondition(RobotLiveClose.message(reason: "app_replaced", status: nil, error: "x").hasPrefix("Un altro collegamento dell’app ha preso il robot."), "The reason of a link taken by a newer one, in plain words")
        precondition((0...6).map { RobotAutoLink.delay(failures: $0) } == [3, 6, 12, 24, 30, 30, 30], "Each try a little later, never more than 30 s apart")
        precondition(RobotAutoLink.wantsGestures(link: true, gestures: true, liveOpen: false, ready: true, camera: true) && ![(false, true, false, true, true), (true, false, false, true, true), (true, true, true, true, true), (true, true, false, false, true), (true, true, false, true, false)].contains { RobotAutoLink.wantsGestures(link: $0.0, gestures: $0.1, liveOpen: $0.2, ready: $0.3, camera: $0.4) }, "Gestures by themselves: only with the link on, the robot connected with its camera, and the Live page closed")
        print("PASS automatic link: opens by itself in front, steps aside for other pages, backs off when the robot is away")
        // The Robot tab's switches: an acknowledged command whose state has not changed yet is not a refusal.
        precondition(RobotRemoteSwitchNote.text(wanted: true, state: true, confirmedOn: "on", confirmedOff: "off") == "on" && RobotRemoteSwitchNote.text(wanted: false, state: false, confirmedOn: "on", confirmedOff: "off") == "off", "Confirmed by the robot's own status")
        precondition(RobotRemoteSwitchNote.text(wanted: true, state: false, confirmedOn: "on", confirmedOff: "off") == RobotRemoteSwitchNote.pendingOn && RobotRemoteSwitchNote.text(wanted: true, state: nil, confirmedOn: "on", confirmedOff: "off") == RobotRemoteSwitchNote.pendingOn, "Taken but not on yet: still on its way")
        precondition(RobotRemoteSwitchNote.text(wanted: false, state: true, confirmedOn: "on", confirmedOff: "off") == RobotRemoteSwitchNote.pendingOff && !RobotRemoteSwitchNote.pendingOff.contains("Calibrazione") && RobotRemoteSwitchNote.waitSteps >= 80, "Switching off not confirmed: its own words, and 8 s of patience")
        print("PASS Robot tab switches: confirmed, still on its way, or not switched off")
        // The round stick: centre does nothing, the stronger axis wins, up is forward (screen y grows downwards).
        precondition(RobotRoverStick.move(dx: 0, dy: 0, travel: 60) == nil && RobotRoverStick.move(dx: 10, dy: -10, travel: 60) == nil && RobotRoverStick.move(dx: 0, dy: -22, travel: 60) == .forward, "Near the centre nothing moves")
        precondition(RobotRoverStick.move(dx: 10, dy: -50, travel: 60) == .forward && RobotRoverStick.move(dx: -10, dy: 50, travel: 60) == .back, "Up forward, down back")
        precondition(RobotRoverStick.move(dx: -50, dy: 10, travel: 60) == .turnLeft && RobotRoverStick.move(dx: 50, dy: -10, travel: 60) == .turnRight, "Left and right turn on the spot")
        precondition(RobotRoverStick.move(dx: 100, dy: 0, travel: 0) == nil && RobotRoverStick.move(dx: .nan, dy: 50, travel: 60) == nil, "Nonsense gives no move")
        precondition(RobotRoverStick.speed(dx: 0, dy: -10, travel: 100) == nil && RobotRoverStick.speed(dx: 0, dy: -31, travel: 100) == RobotRoverStick.minSpeed, "Just past the dead zone: slow")
        precondition(RobotRoverStick.speed(dx: 0, dy: -100, travel: 100) == 50 && RobotRoverStick.speed(dx: 0, dy: 300, travel: 100) == 50, "At the rim, and beyond it: the robot's top speed")
        precondition(RobotRoverStick.speed(dx: 0, dy: -65, travel: 100)! < 35, "Half way: still gentle (the square of the distance)")
        precondition((RobotRoverStick.speed(dx: 40, dy: -60, travel: 100)! % 5) == 0, "In steps of 5")
        precondition(RobotRoverKeys.command(.forward, speed: 35)["speed"] as? Int == 35 && RobotRoverKeys.command(.forward)["speed"] == nil && RobotRoverKeys.command(.stop, speed: 35)["speed"] == nil, "Speed only with a move, never with a stop")
        print("PASS rover stick: centre still, stronger axis wins, up forward, sideways turns on the spot")
        // The speaker volume: whole levels 1…10 like the relay and the MOD; 9 is the robot's own default.
        precondition(RobotVolume.command(1)?["level"] as? Int == 1 && RobotVolume.command(10)?["level"] as? Int == 10 && RobotVolume.command(0) == nil && RobotVolume.command(11) == nil && RobotVolume.standard == 9, "Levels 1…10 only, default 9")
        print("PASS robot volume: levels 1…10, default 9")
        precondition(RobotClimate.title(nil) == "Robottino" && RobotClimate.title(RobotClimate(t: 22.3, h: 41.4)) == "Robottino 22° 41%" && RobotClimate.title(RobotClimate(t: .nan, h: 40)) == "Robottino", "Temperature and humidity beside the title only when read")
        print("PASS climate in the Robot tab title")
        // The StickC on the rover (29 Nov 2026): its battery under «Robot collegato.», only when the robot says it.
        let stickcStatus = try! JSONDecoder().decode(RobotLiveStatus.self, from: Data(#"{"connected":true,"hardwareVerified":true,"calibrated":true,"motion":true,"motionEnabled":true,"camera":true,"audio":true,"screen":true,"rover":true,"stickc":{"v":3.49,"pct":5,"charging":true,"powered":true}}"#.utf8))
        precondition(RobotStickC.text(stickcStatus.stickc) == "StickC del rover: 5 % (3,49 V), in carica" && RobotStickC.text(nil) == nil
            && RobotStickC.text(RobotStickC(v: 3.9, pct: 70, charging: false, powered: false)) == "StickC del rover: 70 % (3,90 V), a batteria (rover spento?)"
            && RobotStickC.text(RobotStickC(v: 3.6, pct: 10, charging: false, powered: false)) == "StickC del rover: 10 % (3,60 V), a batteria, quasi scarico: accendi il rover"
            && RobotStickC.text(RobotStickC(v: 4.15, pct: 100, charging: false, powered: true)) == "StickC del rover: 100 % (4,15 V), alimentato dal rover"
            && RobotStickC.text(RobotStickC(v: 3.9, pct: 150, charging: false, powered: false)) == nil, "The StickC's battery in words")
        print("PASS StickC battery under «Robot collegato.»")
        // «Inizia chiamata» beside «Esplora» (29 Nov 2026): it opens or closes, as the robot says.
        let talkStatus = try! JSONDecoder().decode(RobotLiveStatus.self, from: Data(#"{"connected":true,"hardwareVerified":true,"calibrated":true,"motion":true,"motionEnabled":true,"camera":true,"audio":true,"screen":true,"conversation":true}"#.utf8))
        precondition(talkStatus.conversation == true && RobotTalkKey.title(talking: false) == "Inizia chiamata" && RobotTalkKey.title(talking: true) == "Chiudi chiamata"
            && RobotTalkKey.command(talking: false)["on"] as? Bool == true && RobotTalkKey.command(talking: true)["on"] as? Bool == false, "The robot's conversation key")
        print("PASS «Inizia chiamata» beside «Esplora»")
        // A link that died without a word (29 Nov 2026, 4G): nothing from the relay, which answers every ping, for 15 s.
        precondition(!RobotLinkWatch.isLost(sinceHeard: 5) && !RobotLinkWatch.isLost(sinceHeard: 15) && RobotLinkWatch.isLost(sinceHeard: 15.5)
            && !RobotLinkWatch.isLost(sinceHeard: .nan) && RobotLinkWatch.silentAfter >= 3 * 5, "Three pings without an answer: the link is lost")
        print("PASS a silent link is closed and opened again")
        // The link's status against the service's own (29 Nov 2026, 21:03: «Robot offline» on the app, connected on the service).
        let decode = { (text: String) in try! JSONDecoder().decode(RobotLiveStatus.self, from: Data(text.utf8)) }
        let base = #""hardwareVerified":true,"calibrated":true,"motion":true,"motionEnabled":true,"camera":true,"audio":true,"screen":true"#
        let offline = decode("{\"connected\":false,\(base)}"), online = decode("{\"connected\":true,\(base)}"), calling = decode("{\"connected\":true,\"conversation\":true,\(base)}")
        precondition(RobotLinkWatch.differs(link: offline, cloud: online) && RobotLinkWatch.differs(link: online, cloud: calling) && RobotLinkWatch.differs(link: calling, cloud: online)
            && !RobotLinkWatch.differs(link: online, cloud: online) && !RobotLinkWatch.differs(link: calling, cloud: calling) && !RobotLinkWatch.differs(link: nil, cloud: online)
            && RobotLinkWatch.mismatchesToReconnect >= 2, "The link's status that does not match the service's, twice in a row: opened again")
        print("PASS a link with an old status is opened again")
        precondition(RobotTalkKey.state(link: online, cloud: calling)?.conversation == true && RobotTalkKey.state(link: calling, cloud: online)?.conversation != true
            && RobotTalkKey.state(link: calling, cloud: nil)?.conversation == true && RobotTalkKey.state(link: nil, cloud: nil) == nil, "The keys follow the service's own status first")
        print("PASS «Inizia chiamata» follows the service's status")
        // The Robot tab's switches read their own state back (21 Nov 2026: «Chiamata se mi guardi per 10 secondi»).
        var switches = RobotLiveStatus(connected: true, hardwareVerified: true, calibrated: true, motion: true, motionEnabled: true, roverFollow: false, gazeCall: true, camera: true, audio: true, screen: true, simulated: nil, conversation: nil)
        precondition(switches.switchState("motionEnabled") == true && switches.switchState("roverFollow") == false && switches.switchState("gazeCall") == true && switches.switchState("other") == nil, "Each switch reads its own key")
        switches.gazeCall = nil
        precondition(switches.switchState("gazeCall") == nil, "An older robot that does not say: unknown, not off")
        let switchesDecoded = try! JSONDecoder().decode(RobotLiveStatus.self, from: Data(#"{"connected":true,"hardwareVerified":true,"calibrated":true,"motion":true,"motionEnabled":true,"camera":true,"audio":true,"screen":true,"gazeCall":true}"#.utf8))
        precondition(switchesDecoded.switchState("gazeCall") == true, "The service's status carries it")
        let forceDecoded = try! JSONDecoder().decode(RobotLiveStatus.self, from: Data(#"{"connected":true,"hardwareVerified":true,"calibrated":true,"motion":true,"motionEnabled":true,"camera":true,"audio":true,"screen":true,"force":false}"#.utf8))
        precondition(forceDecoded.switchState("force") == false && switchesDecoded.switchState("force") == nil, "The Force switch reads its own key; an older robot: unknown")
        print("PASS Robot tab switches read their own state")
        // Studio and Live share the link: leaving Live keeps it only if nothing there films, listens or is starting.
        precondition(RobotLiveLeave.keepsLink(camera: false, screen: false, following: false, phoneFollowing: false, mirroring: false, calling: false, busy: false), "Nothing running: the link stays for Studio and the rover")
        let leavingLive: [(Bool, Bool, Bool, Bool, Bool, Bool, Bool)] = [(true,false,false,false,false,false,false),(false,true,false,false,false,false,false),(false,false,true,false,false,false,false),(false,false,false,true,false,false,false),(false,false,false,false,true,false,false),(false,false,false,false,false,true,false),(false,false,false,false,false,false,true)]
        precondition(leavingLive.allSatisfy { !RobotLiveLeave.keepsLink(camera: $0.0, screen: $0.1, following: $0.2, phoneFollowing: $0.3, mirroring: $0.4, calling: $0.5, busy: $0.6) }, "Camera, screen image, following, imitation, call or a starting operation: leaving closes the link")
        print("PASS leaving Live: link kept only when nothing films, listens or is starting")
        func liveStatus(conversation: Bool?, motion: Bool = true, camera: Bool = true, connected: Bool = true, simulated: Bool? = nil) -> RobotLiveStatus {
            RobotLiveStatus(connected: connected, hardwareVerified: true, calibrated: true, motion: motion, motionEnabled: motion, camera: camera, audio: true, screen: true, simulated: simulated, conversation: conversation)
        }
        precondition(RobotConversationFollowRule.shouldStart(liveStatus(conversation: true), enabled: true, pageOpen: false), "A conversation with motions and camera ready: follow")
        precondition(!RobotConversationFollowRule.shouldStart(liveStatus(conversation: nil), enabled: true, pageOpen: false), "An older robot that does not say: never")
        precondition(!RobotConversationFollowRule.shouldStart(liveStatus(conversation: true), enabled: false, pageOpen: false) && !RobotConversationFollowRule.shouldStart(liveStatus(conversation: true), enabled: true, pageOpen: true), "Switched off, or a page uses the Live channel")
        precondition(!RobotConversationFollowRule.shouldStart(liveStatus(conversation: true, motion: false), enabled: true, pageOpen: false) && !RobotConversationFollowRule.shouldStart(liveStatus(conversation: true, camera: false), enabled: true, pageOpen: false) && !RobotConversationFollowRule.shouldStart(liveStatus(conversation: true, simulated: true), enabled: true, pageOpen: false))
        precondition(RobotConversationFollowRule.shouldStop(liveStatus(conversation: false), enabled: true, pageOpen: false) && RobotConversationFollowRule.shouldStop(nil, enabled: true, pageOpen: false) && RobotConversationFollowRule.shouldStop(liveStatus(conversation: true), enabled: true, pageOpen: true), "Conversation over, link lost or a page opened: stop")
        precondition(!RobotConversationFollowRule.shouldStop(liveStatus(conversation: true), enabled: true, pageOpen: false))
        precondition(RobotFaceFollow.accepts(confidence: 0.75) && RobotFaceFollow.accepts(confidence: 0.5) && !RobotFaceFollow.accepts(confidence: 0.49) && !RobotFaceFollow.accepts(confidence: .nan), "A backlit face from the robot camera (0.75) is followed")
        print("PASS face following during a conversation: starts and stops on the robot's state; backlit faces are followed")
        print("PASS robot camera is the default available face source alongside optional phone camera")
        let videoPacket = RobotMediaPacket(kind: 1, sequence: 42, width: 160, height: 120, payload: Data(repeating: 0x7f, count: 38400))
        let wire = try! videoPacket.encoded(), decoded = try! RobotMediaPacket.decode(wire)
        precondition(wire.count == 38412 && decoded.sequence == 42 && decoded.payload == videoPacket.payload)
        // A camera picture as a JPEG (kind 8, 14 Nov 2026): whole in one message, bounded, and it must begin as a JPEG.
        var jpeg = Data(repeating: 0x11, count: 5000); jpeg[0] = 0xFF; jpeg[1] = 0xD8
        let jpegPacket = try! RobotMediaPacket.decode(RobotMediaPacket(kind: 8, sequence: 44, width: 160, height: 120, payload: jpeg).encoded())
        precondition(jpegPacket.kind == 8 && jpegPacket.width == 160 && jpegPacket.height == 120 && jpegPacket.payload == jpeg)
        do { _ = try RobotMediaPacket(kind: 8, sequence: 1, width: 160, height: 120, payload: Data(repeating: 0x11, count: 5000)).encoded(); preconditionFailure("A picture that is not a JPEG was accepted") } catch {}
        do { _ = try RobotMediaPacket(kind: 8, sequence: 1, width: 160, height: 120, payload: jpeg + Data(count: RobotMediaPacket.jpegMax)).encoded(); preconditionFailure("An oversized JPEG was accepted") } catch {}
        do { _ = try RobotMediaPacket(kind: 8, sequence: 1, width: 321, height: 240, payload: jpeg).encoded(); preconditionFailure("A JPEG wider than the camera was accepted") } catch {}
        precondition(RobotLiveClient.cameraStart["jpeg"] as? Bool == true, "the app asks the robot for JPEG pictures")
        precondition(RobotLiveClient.mayQueue(action: "motion", pending: 3) && !RobotLiveClient.mayQueue(action: "motion", pending: 4) && !RobotLiveClient.mayQueue(action: "track.stop", pending: 4) && RobotLiveClient.mayQueue(action: "stop", pending: 4) && RobotLiveClient.mayQueue(action: "stop", pending: 9), "Four commands waiting hold back a fifth, never STOP")
        precondition(RobotLiveClient.mayQueue(action: "explore", pending: 4, on: false) && RobotLiveClient.mayQueue(action: "explore", pending: 7, on: false) && !RobotLiveClient.mayQueue(action: "explore", pending: 8, on: false) && !RobotLiveClient.mayQueue(action: "explore", pending: 4, on: true), "Stopping exploration passes a full queue within the eight-command limit")
        precondition(RobotLiveClient.mayQueue(action: "rover", pending: 4, move: "stop") && RobotLiveClient.mayQueue(action: "rover", pending: 7, move: "stop") && !RobotLiveClient.mayQueue(action: "rover", pending: 8, move: "stop") && !RobotLiveClient.mayQueue(action: "rover", pending: 4, move: "forward"), "The rover's stop passes a full queue, up to eight; a move does not (code review, 19 Nov 2026)")
        print("PASS JPEG camera pictures: one bounded message, asked for with camera.start")
        let audioPacket = RobotMediaPacket(kind: 3, sequence: 43, width: 0, height: 0, payload: Data(repeating: 0, count: 640))
        precondition((try! RobotMediaPacket.decode(audioPacket.encoded())).payload.count == 640)
        print("PASS production media wire round-trips RGB565 and PCM16 with bounded packet sizes")
        do {
            // Audio of the Live call: the same values as firmware/stackchan-mod/live-wire.test.mjs.
            func pcm(_ samples: [Int]) -> Data { var data = Data(capacity: samples.count * 2); for s in samples { let v = UInt16(bitPattern: Int16(s)); data.append(UInt8(v & 0xFF)); data.append(UInt8(v >> 8)) }; return data }
            func steady(_ value: Int) -> [UInt8] { var packer = RobotCallAudio.Packer(); return Array(packer.add(pcm(Array(repeating: value, count: 1600)))[0].dropFirst(2).prefix(3)) }
            func heard(_ law: [UInt8], _ player: inout RobotCallAudio.Player) -> [Int] { player.samples(Data(RobotCallAudio.marker + law))!.map { Int($0) } }
            var silentPacker = RobotCallAudio.Packer(); let silent = silentPacker.add(Data(count: 3200))
            precondition(silent.count == 1 && silent[0].count == 802 && Array(silent[0].prefix(2)) == [0xB1, 0x08])
            precondition(silent[0].dropFirst(2).allSatisfy { $0 == 0xFF })
            precondition(steady(1000) == [0xD4, 0xCE, 0xCE]); precondition(steady(-1000) == [0x54, 0x4E, 0x4E])
            precondition(steady(32767) == [0x87, 0x80, 0x80]); precondition(steady(-32768) == [0x07, 0x00, 0x00])
            precondition(steady(-1) == [0x7F, 0x7F, 0x7F]); precondition(steady(0) == [0xFF, 0xFF, 0xFF])
            var player = RobotCallAudio.Player()
            precondition(heard([0xCE, 0xCE, 0x4E, 0x4E], &player) == [494, 988, 988, 988, 0, -988, -988, -988])
            player.clear(); precondition(heard([0x80, 0x00], &player) == [16062, 32124, 0, -32124])
            player.clear(); precondition(heard([0xFF, 0x7F], &player) == [0, 0, 0, 0])
            player.clear(); _ = heard([0xCE, 0xCE], &player); precondition(player.last == 988)
            precondition(heard([0xCE, 0xCE], &player) == [988, 988, 988, 988])
            let levels: [Int] = (0..<3200).map { ($0 * 7919) % 65536 - 32768 }, whole = pcm(levels)
            var packer = RobotCallAudio.Packer(); let pieces = packer.add(whole)
            var sum = 0, mix = 0
            for piece in pieces { for byte in piece.dropFirst(2) { sum += Int(byte); mix = (mix * 31 + Int(byte)) % 65521 } }
            precondition(pieces.count == 2 && sum == 146413 && mix == 4571)
            precondition(Array(pieces[0].dropFirst(2).prefix(6)) == [9, 15, 76, 146, 148, 13])
            player.clear(); var total = 0, mixed = 0
            for piece in pieces { for sample in player.samples(piece)! { total += Int(sample); mixed = (mixed * 31 + Int(UInt16(bitPattern: sample))) % 65521 } }
            precondition(total == -163170 && mixed == 7895 && player.last == -4604)
            // Reads of any size make the same pieces; an odd sample waits for the next read, a stray byte is left out.
            var cut = RobotCallAudio.Packer(), parts = [Data]()
            for (from, to) in [(0, 1), (1, 2), (2, 5), (5, 6), (6, 807), (807, 1600), (1600, 1601), (1601, 2999), (2999, 3200)] { parts += cut.add(whole.subdata(in: from * 2..<to * 2)) }
            precondition(parts == pieces)
            var stray = RobotCallAudio.Packer(); precondition(stray.add(Data(count: 3203)).count == 1)
            var cleared = RobotCallAudio.Packer(); precondition(cleared.add(whole.prefix(2002)).isEmpty); cleared.clear(); precondition(cleared.add(whole) == pieces)
            // Only this format is call audio: the marker, an even number of bytes, 0.2 s at most.
            let mark: [UInt8] = [0xB1, 0x08]
            precondition(RobotCallAudio.length(pieces[0]) == 800 && RobotCallAudio.length(Data(mark + [UInt8](repeating: 0xFF, count: 1600))) == 1600)
            precondition(RobotCallAudio.length(Data(mark + [0xFF, 0xFF])) == 2 && RobotCallAudio.length(Data(count: 640)) == 0 && RobotCallAudio.length(Data()) == 0)
            precondition(RobotCallAudio.length(Data(mark)) == 0 && RobotCallAudio.length(Data(mark + [0xFF, 0xFF, 0xFF])) == 0)
            precondition(RobotCallAudio.length(Data(mark + [UInt8](repeating: 0xFF, count: 1602))) == 0)
            precondition(RobotCallAudio.length(Data([0xB1, 0x09, 0xFF, 0xFF])) == 0 && RobotCallAudio.length(Data([0xB0, 0x08, 0xFF, 0xFF])) == 0)
            precondition(player.samples(Data(count: 640)) == nil, "the 16 kHz PCM16 of before is not played")
            precondition((try! RobotMediaPacket.decode(RobotMediaPacket(kind: 3, sequence: 44, width: 0, height: 0, payload: pieces[0]).encoded())).payload == pieces[0])
            print("PASS call audio: 8 kHz µ-law in pieces of a tenth of a second behind a marker, same values as the robot; anything else is not played")
        }
        for bad in [RobotMediaPacket(kind: 1, sequence: 1, width: 161, height: 120, payload: Data()), RobotMediaPacket(kind: 3, sequence: 0, width: 0, height: 0, payload: Data([1,2])), RobotMediaPacket(kind: 3, sequence: 1, width: 0, height: 0, payload: Data([1]))] {
            do { _ = try bad.encoded(); preconditionFailure("Invalid media accepted") } catch {}
        }
        var corruptPacket = wire; corruptPacket[0] = 0
        do { _ = try RobotMediaPacket.decode(corruptPacket); preconditionFailure("Bad header accepted") } catch {}
        precondition(RobotFacePose(yaw: 10, pitch: -10, leftEye: 0, rightEye: 1, mouth: 0.5).valid())
        precondition(!RobotFacePose(yaw: .nan, pitch: 0, leftEye: 1, rightEye: 1, mouth: 0).valid())
        precondition(!RobotFacePose(yaw: 11, pitch: 0, leftEye: 1, rightEye: 1, mouth: 0).valid())
        print("PASS invalid media, replay sequence zero, and unsafe face/head values are rejected")

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [BackendProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        var saved = "test-only-token"
        var saves = 0
        let store = RobotStore(loadToken: { saved }, saveToken: { saved = $0; saves += 1 }, session: session)
        precondition(store.token == saved)
        await store.restoreConnection()
        precondition(store.connected && store.provider == "openai" && BackendProtocol.count == 2)
        precondition(saves == 0, "Startup must reuse the vault without rewriting it")
        await store.restoreConnection()
        precondition(store.connected && BackendProtocol.count == 4, "Foreground must recheck the backend")
        precondition(BackendProtocol.authHeaders.allSatisfy { $0 == "Bearer test-only-token" })
        print("PASS saved token restored and foreground connection refreshed automatically")

        store.token = "  replacement-test-token\n"
        await store.connect()
        precondition(store.connected && saved == "replacement-test-token" && saves == 1)
        let relaunched = RobotStore(loadToken: { saved }, session: session)
        await relaunched.restoreConnection()
        precondition(relaunched.connected && relaunched.token == saved)
        print("PASS valid token saved once and reused after app relaunch")

        BackendProtocol.status = 401
        store.token = "invalid-test-token"
        await store.connect()
        precondition(!store.connected && saved == "replacement-test-token" && saves == 1)
        await relaunched.restoreConnection()
        precondition(!relaunched.connected && relaunched.status.contains("Token non valido"))
        print("PASS invalid credentials do not overwrite the saved token or report connected")

        BackendProtocol.status = 400; BackendProtocol.errorBody = "{\"error\":\"secret_not_allowed\"}"
        await relaunched.saveMemory("dato di prova")
        precondition(!relaunched.lastSucceeded && relaunched.status.contains("password"), "Rejected memories must explain why")
        BackendProtocol.errorBody = "{\"error\":\"unexpected\"}"
        await relaunched.saveMemory("dato di prova")
        precondition(relaunched.status == "Operazione non riuscita (400).")
        BackendProtocol.errorBody = nil
        precondition(RobotMemoryItem(id: "a", text: "x", kind: "fact").kindName == "Detto a voce")
        print("PASS backend error codes become readable Italian messages; memory kinds are translated")

        let requests = BackendProtocol.count
        let empty = RobotStore(loadToken: { "" }, session: session)
        await empty.restoreConnection()
        precondition(!empty.connected && BackendProtocol.count == requests)
        print("PASS missing token prompts setup without network requests")

        let diagnostics = RobotTests()
        let beforeSimulation = BackendProtocol.count
        diagnostics.move(x: 1, y: 1)
        precondition(diagnostics.yaw == 0 && diagnostics.pitch == 0, "Neither simulation nor the real robot: the joystick does nothing")
        diagnostics.simulation = true
        diagnostics.move(x: 3, y: -3)
        precondition(diagnostics.yaw == 90 && diagnostics.pitch == -85, "Simulation uses the robot's range: 90° sideways, 85° up")
        diagnostics.move(x: -3, y: 1)
        precondition(diagnostics.yaw == -90 && diagnostics.pitch == 0, "The K151 head never looks down")
        diagnostics.stop()
        precondition(diagnostics.yaw == 0 && diagnostics.pitch == 0)
        precondition(BackendProtocol.count == beforeSimulation, "Simulation must never send robot commands")
        print("PASS movement simulation is bounded and sends no network commands")

        diagnostics.simulation = false
        BackendProtocol.status = 200
        await diagnostics.check(using: relaunched)
        precondition(diagnostics.caps?.hardwareVerified == true && diagnostics.status.hasPrefix("Robot collegato. Hardware verificato: sì"), diagnostics.status)
        precondition(!diagnostics.canDrive && !diagnostics.driving && diagnostics.status.contains("attiva Hardware, Calibrazione e Movimenti"), "Without motions on, the real joystick stays off and says how to turn them on")
        BackendProtocol.errorBody = "{\"connected\":true,\"hardwareVerified\":true,\"calibrated\":true,\"motion\":true,\"camera\":true,\"motionEnabled\":true}"
        await diagnostics.check(using: relaunched)
        precondition(diagnostics.canDrive && !diagnostics.driving, "Motions on: the real joystick can start, but only on request")
        BackendProtocol.errorBody = "{\"connected\":false,\"hardwareVerified\":false,\"calibrated\":false,\"motion\":false,\"camera\":false,\"motionEnabled\":false}"
        await diagnostics.check(using: relaunched)
        precondition(!diagnostics.canDrive && diagnostics.status.contains("non è collegato al servizio"))
        BackendProtocol.errorBody = nil
        BackendProtocol.status = 404
        await diagnostics.check(using: relaunched)
        precondition(diagnostics.caps == nil && !diagnostics.canDrive && diagnostics.status.hasPrefix("Verifica robot non riuscita"))
        BackendProtocol.status = 200
        print("PASS Test page reads the real robot state; the real joystick needs motions on and an explicit start")

        let networkCount = BackendProtocol.count
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("robottino-studio-tests-\(UUID())")
        let url = directory.appendingPathComponent("dances.json")
        let simulated = StudioSimulator(delay: { _ in await Task.yield() })
        let studio = RobotStudio(storageURL: url, simulator: simulated)
        studio.save()
        precondition(studio.library.count == 1)
        let originalID = studio.draft.id
        studio.draft.name = "Saluto modificato"; studio.save()
        precondition(studio.library.count == 1 && studio.library[0].name == "Saluto modificato")
        studio.duplicate(); precondition(studio.draft.id != originalID); studio.save()
        let reloaded = RobotStudio(storageURL: url)
        precondition(reloaded.library.count == 2)
        reloaded.delete(reloaded.library[0]); precondition(reloaded.library.count == 1)
        let attributes = try! FileManager.default.attributesOfItem(atPath: url.path)
        precondition((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        print("PASS dance create, rename, duplicate, reload and delete persist privately")

        let exported = try! studio.exportDraft()
        let imported = RobotStudio(storageURL: directory.appendingPathComponent("import.json"))
        try! imported.importDance(exported)
        precondition(imported.draft.name == studio.draft.name && imported.draft.id != studio.draft.id)
        precondition(imported.library.isEmpty, "Import must not auto-save or replace existing dances")
        let beforeBadImport = imported.draft
        do { try imported.importDance(Data("{\"version\":99}".utf8)); preconditionFailure("Bad file accepted") } catch {}
        do { try imported.importDance(Data(repeating: 65, count: 65537)); preconditionFailure("Oversized file accepted") } catch {}
        precondition(imported.draft == beforeBadImport)
        print("PASS export/import preserves steps with fresh IDs and rejects bad files without mutation")

        var invalid = StudioDance()
        invalid.frames[0].yaw = .nan
        do { try invalid.validate(); preconditionFailure("NaN accepted") } catch {}
        invalid.frames = [StudioFrame(durationMs: Int.max)]
        do { try invalid.validate(); preconditionFailure("Overflow duration accepted") } catch {}
        invalid.frames = (0..<13).map { _ in StudioFrame(durationMs: 5000) }
        do { try invalid.validate(); preconditionFailure("Long sequence accepted") } catch {}
        invalid.frames = []; do { try invalid.validate(); preconditionFailure("Empty sequence accepted") } catch {}
        let repeated = StudioFrame(); invalid.frames = [repeated, repeated]
        do { try invalid.validate(); preconditionFailure("Duplicate frame ID accepted") } catch {}
        print("PASS finite pose, duration, sequence length and unique frame IDs are validated")

        let corruptURL = directory.appendingPathComponent("corrupt.json")
        let corrupt = Data("not a dance library".utf8); try! corrupt.write(to: corruptURL)
        let damaged = RobotStudio(storageURL: corruptURL); damaged.save()
        precondition(try! Data(contentsOf: corruptURL) == corrupt)
        print("PASS unreadable library is preserved rather than overwritten")

        do { _ = try await simulated.send(StudioFrame()); preconditionFailure("Disconnected command accepted") } catch {}
        await simulated.connect()
        let commandID = UUID(), frame = StudioFrame(yaw: 5, expression: .happy)
        let first = try! await simulated.send(frame, commandID: commandID)
        let duplicate = try! await simulated.send(frame, commandID: commandID)
        precondition(first == duplicate && simulated.lastAck?.sequence == 1)
        do { _ = try await simulated.send(StudioFrame(yaw: -5), commandID: commandID); preconditionFailure("Reused ID with changed payload accepted") } catch {}
        precondition(simulated.pose == frame)
        simulated.failure = .reject
        do { _ = try await simulated.send(StudioFrame(yaw: -5)); preconditionFailure("Rejected command applied") } catch {}
        precondition(simulated.pose == frame)
        simulated.failure = .timeout
        do { _ = try await simulated.send(StudioFrame(yaw: -5)); preconditionFailure("Timeout command applied") } catch {}
        precondition(simulated.link == .fault && simulated.pose == frame)
        print("PASS simulated ACK deduplication, rejection and timeout never apply unconfirmed poses")

        var hold = false
        var continuation: CheckedContinuation<Void, Error>?
        let racing = StudioSimulator(delay: { _ in
            if hold { try await withCheckedThrowingContinuation { continuation = $0 } }
        })
        await racing.connect(); hold = true
        let pendingCommand = Task { try await racing.send(StudioFrame(yaw: 10)) }
        for _ in 0..<50 { if continuation != nil { break }; await Task.yield() }
        precondition(continuation != nil && racing.pending)
        do { _ = try await racing.send(StudioFrame()); preconditionFailure("Overlapping command accepted") } catch {}
        racing.stop(); continuation!.resume()
        do { _ = try await pendingCommand.value; preconditionFailure("Late ACK after STOP accepted") } catch {}
        precondition(racing.pose.yaw == 0 && racing.lastAck == nil && !racing.pending)
        print("PASS STOP invalidates an in-flight command and late ACK; overlapping commands rejected")

        hold = false; await racing.connect(); hold = true; continuation = nil
        let lostCommand = Task { try await racing.send(StudioFrame(yaw: -10)) }
        for _ in 0..<50 { if continuation != nil { break }; await Task.yield() }
        precondition(continuation != nil); racing.disconnect(); continuation!.resume()
        do { _ = try await lostCommand.value; preconditionFailure("Disconnected ACK accepted") } catch {}
        precondition(!racing.connected && racing.pose.yaw == 0)
        print("PASS disconnect drops an in-flight command without reconnecting implicitly")

        simulated.failure = .none; await simulated.connect()
        studio.draft = StudioDance(name: "Test", frames: [StudioFrame(yaw: -5), StudioFrame(yaw: 5), StudioFrame(expression: .blink)])
        studio.play()
        for _ in 0..<500 { if !studio.playing { break }; await Task.yield() }
        precondition(!studio.playing && simulated.pose.expression == .blink && simulated.lastAck?.sequence == 3)
        studio.leave(); precondition(!simulated.connected)
        precondition(BackendProtocol.count == networkCount, "Studio must never contact real backend/robot")
        print("PASS ordered dance playback completes and Studio performs zero network requests")

        hold = true; continuation = nil
        let connecting = Task { await racing.connect() }
        for _ in 0..<50 { if continuation != nil { break }; await Task.yield() }
        precondition(continuation != nil && racing.link == .connecting)
        racing.stop(); continuation!.resume(); await connecting.value
        precondition(racing.link == .disconnected)
        print("PASS STOP cancels a pending connection without leaving a connecting state")

        hold = false; await racing.connect(); hold = true; continuation = nil
        let waiting = Task { try await racing.wait(1000) }
        for _ in 0..<50 { if continuation != nil { break }; await Task.yield() }
        precondition(continuation != nil); racing.disconnect(); continuation!.resume()
        do { try await waiting.value; preconditionFailure("Disconnected frame hold completed") } catch {}
        print("PASS disconnect during a frame hold cannot report successful completion")

        var wave = Data()
        func text(_ string: String) { wave.append(Data(string.utf8)) }
        func u32(_ number: UInt32) { var value = number.littleEndian; withUnsafeBytes(of: &value) { wave.append(contentsOf: $0) } }
        func u16(_ number: UInt16) { var value = number.littleEndian; withUnsafeBytes(of: &value) { wave.append(contentsOf: $0) } }
        text("RIFF"); u32(16036); text("WAVEfmt "); u32(16); u16(1); u16(1); u32(8000); u32(16000); u16(2); u16(16); text("data"); u32(16000); wave.append(Data(repeating: 0, count: 16000))
        let audioURL = directory.appendingPathComponent("sample.wav"); try! wave.write(to: audioURL)
        let defaultStudio = RobotStudio(storageURL: directory.appendingPathComponent("default.json"), defaultMusicURL: audioURL)
        precondition(defaultStudio.draft.musicFile == StudioDance.builtInMusic)
        defaultStudio.removeMusic(); precondition(defaultStudio.draft.musicFile == nil)
        defaultStudio.newDance(); precondition(defaultStudio.draft.musicFile == StudioDance.builtInMusic)
        defaultStudio.removeMusic(); defaultStudio.useDefaultMusic(); precondition(defaultStudio.draft.musicFile == StudioDance.builtInMusic)
        try! defaultStudio.draft.validate()
        print("PASS default dance music can be selected and removed without overwriting imported tracks")
        try! imported.importMusic(from: audioURL); imported.save()
        precondition(imported.draft.musicFile != nil && imported.draft.musicName == "sample.wav")
        let audioReload = RobotStudio(storageURL: directory.appendingPathComponent("import.json"))
        precondition(audioReload.library.first?.musicFile == imported.draft.musicFile)
        let transfer = try! imported.exportDraft()
        try! audioReload.importDance(transfer)
        precondition(audioReload.draft.musicFile == nil, "Imports must never resolve another device's local audio path")
        imported.removeMusic(); precondition(imported.draft.musicFile == nil)
        print("PASS local audio imports and persists; exported dances require a fresh audio selection")

        var unsafeMusic = StudioDance(); unsafeMusic.musicFile = "../../sample.wav"
        do { try unsafeMusic.validate(); preconditionFailure("Unsafe music path accepted") } catch {}
        let invalidAudio = directory.appendingPathComponent("not-a-track.txt"); try! Data("text".utf8).write(to: invalidAudio)
        do { try imported.importMusic(from: invalidAudio); preconditionFailure("Non-audio import accepted") } catch {}
        precondition(BackendProtocol.count == networkCount)
        print("PASS audio path validation and format limits preserve zero network activity")

        var savedNetworks = RobotWiFiProfiles(), networkSaves = 0, networkRemoves = 0
        let networks = RobotNetworkSetup(load: { savedNetworks }, save: { savedNetworks = $0; networkSaves += 1 }, remove: { savedNetworks = RobotWiFiProfiles(); networkRemoves += 1 })
        precondition(networks.profiles.hotspot.ssid == "iPhone 17 Pro Max")
        networks.profiles.home = RobotWiFiProfile(ssid: "Casa", password: "test-only-password")
        precondition(networks.profiles.valid, "An unused default hotspot must not block saving only the home network")
        networks.profiles.home = RobotWiFiProfile(ssid: " home network ", password: "not-a-real-secret")
        networks.profiles.hotspot = RobotWiFiProfile(ssid: "phone-network", password: "test-hotspot-only")
        precondition(networks.saveOnPhone()); precondition(networkSaves == 1 && savedNetworks.home.ssid == " home network ")
        let restoredNetworks = RobotNetworkSetup(load: { savedNetworks }, save: { _ in }, remove: {})
        precondition(restoredNetworks.profiles == savedNetworks && !restoredNetworks.canSendToRobot)
        restoredNetworks.concealDraft(); precondition(restoredNetworks.profiles.home.password.isEmpty && restoredNetworks.profiles.hotspot.password.isEmpty)
        restoredNetworks.restorePasswords(); precondition(restoredNetworks.profiles == savedNetworks)
        networks.profiles.hotspot.ssid = networks.profiles.home.ssid; precondition(!networks.saveOnPhone()); precondition(networkSaves == 1)
        let failingNetworks = RobotNetworkSetup(load: { savedNetworks }, save: { _ in throw URLError(.cannotWriteToFile) }, remove: {})
        precondition(!failingNetworks.saveOnPhone() && failingNetworks.message.contains("non riuscito"))
        precondition(!RobotWiFiProfile(ssid: String(repeating: "à", count: 17), password: "test-only-password").valid)
        precondition(!RobotWiFiProfile(ssid: "network", password: "short").valid)
        // The vault could not be read at start (iPhone locked): a save never blanks the profiles it did not show
        // (code review, 19 Nov 2026); once readable, what was not typed comes from the saved ones.
        var locked = true, vault = RobotWiFiProfiles(); vault.home = RobotWiFiProfile(ssid: "Casa", password: "test-only-password"); vault.hotspot = RobotWiFiProfile(ssid: "phone-network", password: "test-hotspot-only")
        let lockedNetworks = RobotNetworkSetup(load: { if locked { throw URLError(.userAuthenticationRequired) }; return vault }, save: { vault = $0 }, remove: {})
        lockedNetworks.profiles.home = RobotWiFiProfile(ssid: "Ufficio", password: "test-office-only")
        precondition(!lockedNetworks.saveOnPhone() && vault.hotspot.ssid == "phone-network", "Not saved while the saved profiles are unread")
        locked = false
        precondition(lockedNetworks.saveOnPhone() && vault.home.ssid == "Ufficio" && vault.hotspot == RobotWiFiProfile(ssid: "phone-network", password: "test-hotspot-only"), "The hotspot not shown is kept")
        locked = true; let unread = RobotNetworkSetup(load: { if locked { throw URLError(.userAuthenticationRequired) }; return vault }, save: { vault = $0 }, remove: {}); locked = false
        unread.restorePasswords(); precondition(unread.profiles == vault, "Read later: the whole profiles, names too")
        networks.clearOnPhone(); precondition(networkRemoves == 1 && savedNetworks.home.empty && savedNetworks.hotspot.empty)
        print("PASS two WiFi profiles persist through injected secure vault, preserve exact SSIDs, reject invalid/duplicate networks and clear draft passwords")
        BackendProtocol.status = 200
        let beforeWiFiCheck = BackendProtocol.count
        await restoredNetworks.check(using: store)
        precondition(BackendProtocol.count == beforeWiFiCheck + 1 && restoredNetworks.online && BackendProtocol.requestPaths.last == "/api/robot/status" && BackendProtocol.requestBodySizes.last == 0)
        precondition(!restoredNetworks.canSendToRobot && restoredNetworks.reach == .online)
        if store.connected { precondition(restoredNetworks.summary(for: store) == "Servizio collegato e robot raggiungibile via internet.", "One sentence for backend and robot") }
        precondition(RobotNetworkSetup(load: { savedNetworks }, save: { _ in }, remove: {}).summary(for: empty).hasPrefix("Non collegato"), "No token: a single setup hint")
        print("PASS WiFi online check uses existing authenticated status; no provisioning is enabled; status is one sentence")

        let openStart = RobotVoiceProtocol.parse("{\"type\":\"session.started\"}", provider: .openai)
        precondition(openStart == [.ready(inputRate: 24000, outputRate: 24000)])
        let elevenStart = RobotVoiceProtocol.parse("{\"type\":\"conversation_initiation_metadata\",\"conversation_initiation_metadata_event\":{\"user_input_audio_format\":\"pcm_16000\",\"agent_output_audio_format\":\"pcm_22050\"}}", provider: .elevenlabs)
        precondition(elevenStart == [.ready(inputRate: 16000, outputRate: 22050)])
        precondition(RobotVoiceProtocol.parse("{\"type\":\"conversation_initiation_metadata\",\"conversation_initiation_metadata_event\":{\"agent_output_audio_format\":\"ulaw_8000\"}}", provider: .elevenlabs) == [.failure("Formato audio del provider non supportato.")])
        let loud = Data((0..<320).flatMap { i -> [UInt8] in let v = Int16(i % 2 == 0 ? 6000 : -6000); return [UInt8(truncatingIfNeeded: v), UInt8(truncatingIfNeeded: v >> 8)] })
        precondition(RobotVoiceProtocol.parse("{\"type\":\"audio\",\"audio_event\":{\"audio_base_64\":\"\(loud.base64EncodedString())\"}}", provider: .elevenlabs) == [.audio(loud)])
        precondition(RobotVoiceProtocol.parse("{\"type\":\"session.output_audio.delta\",\"delta\":\"AQ==\"}", provider: .openai).isEmpty, "Odd-sized PCM is dropped")
        precondition(RobotVoiceProtocol.parse("{\"type\":\"ping\",\"ping_event\":{\"event_id\":7}}", provider: .elevenlabs) == [.pong("7")] && RobotVoiceProtocol.pongMessage("7") == "{\"type\":\"pong\",\"event_id\":7}")
        precondition(RobotVoiceProtocol.parse("{\"type\":\"interruption\"}", provider: .elevenlabs) == [.interrupt] && RobotVoiceProtocol.parse("{\"type\":\"session.input_audio.speech_started\"}", provider: .openai) == [.interrupt])
        precondition(RobotVoiceProtocol.mouthLevel(loud) == 0.8 && RobotVoiceProtocol.mouthLevel(Data(count: 640)) == 0)
        precondition(RobotVoiceProtocol.audioMessage(Data([1, 2]), provider: .openai) == "{\"type\":\"session.input_audio.append\",\"audio\":\"AQI=\"}" && RobotVoiceProtocol.audioMessage(Data([1, 2]), provider: .elevenlabs) == "{\"user_audio_chunk\":\"AQI=\"}")
        var transcript = RobotVoiceTranscript()
        precondition(transcript.apply(.userText("Ricorda che ", final: false)) == nil && transcript.apply(.userText("amo il mare", final: false)) == nil)
        precondition(transcript.apply(.assistantText("Va bene")) == "Ricorda che amo il mare", "OpenAI user turn ends when Robottino answers")
        precondition(transcript.lines.map(\.text) == ["Ricorda che amo il mare", "Va bene"])
        precondition(transcript.apply(.userText("Dimentica tutto", final: true)) == "Dimentica tutto")
        precondition(RobotVoiceProtocol.isMemoryPhrase("Ricorda che amo il mare") && RobotVoiceProtocol.isMemoryPhrase(" dimentica tutto.") && RobotVoiceProtocol.isMemoryPhrase("Robottino, ricordati che piove") && !RobotVoiceProtocol.isMemoryPhrase("Che bella giornata"))
        precondition(RobotVoiceProtocol.parse("{\"type\":\"memory.result\",\"error\":\"invalid_command\"}", provider: .openai).isEmpty, "Ordinary sentences are ignored silently")
        let challenge = RobotVoiceProtocol.parse("{\"type\":\"memory.result\",\"result\":{\"confirmation\":\"tok\",\"requiresConfirmation\":true}}", provider: .openai)
        guard case .memory(_, let token)? = challenge.first, token == "tok" else { preconditionFailure("Clear-all needs an on-screen confirmation") }
        guard case .memory(let note, nil)? = RobotVoiceProtocol.parse("{\"type\":\"memory.result\",\"result\":{\"error\":\"ambiguous\",\"memories\":[]}}", provider: .openai).first, note.contains("più preciso") else { preconditionFailure("Ambiguous forget must not report success") }
        precondition(RobotVoiceProtocol.clearMessage(confirmation: "tok")?.contains("\"confirmation\":\"tok\"") == true)
        print("PASS voice protocol: both providers, audio formats, interruptions, mouth level, transcript turns and memory confirmations")

        precondition(RobotTimerCommand.parse("Robottino, ricordami tra 10 minuti di chiamare la mamma.") == .set(seconds: 600, label: "chiamare la mamma"))
        precondition(RobotTimerCommand.parse("Metti un timer di cinque minuti") == .set(seconds: 300, label: ""))
        precondition(RobotTimerCommand.parse("Svegliami tra mezz’ora") == .set(seconds: 1800, label: ""))
        precondition(RobotTimerCommand.parse("Ricordami tra un’ora e mezza") == .set(seconds: 5400, label: ""))
        precondition(RobotTimerCommand.parse("Timer di 1 ora e 20 minuti") == .set(seconds: 4800, label: ""))
        precondition(RobotTimerCommand.parse("Timer di 30 secondi per la pasta") == .set(seconds: 30, label: "la pasta"))
        precondition(RobotTimerCommand.parse("Avvisami fra un quarto d'ora che devo uscire") == .set(seconds: 900, label: "devo uscire"))
        precondition(RobotTimerCommand.parse("Facciamo un pomodoro") == .pomodoro && RobotTimerCommand.parse("Annulla il timer") == .cancel && RobotTimerCommand.parse("Quanto manca?") == .status)
        precondition(RobotTimerCommand.parse("timer di 2 secondi") == .invalid && RobotTimerCommand.parse("Ricordami che mi piace il mare") == nil && RobotTimerCommand.parse("Che ore sono?") == nil)
        precondition(RobotTimerCommand.duration(4800) == "1 ora e 20 minuti" && RobotTimerCommand.duration(90) == "1 minuto e 30 secondi")
        precondition(RobotReplyMood.from("Sì, certo!") == RobotReplyMood(expression: "neutral", gesture: "nod") && RobotReplyMood.from("Ahahah, che ridere") == RobotReplyMood(expression: "happy", gesture: nil) && RobotReplyMood.from("Ciao! Che bello vederti")?.expression == "neutral" && RobotReplyMood.from("Mi dispiace, non lo trovo.")?.expression == "sad" && RobotReplyMood.from("Mi dispiace, non lo trovo. Però posso cercarlo")?.expression == "neutral" && RobotReplyMood.from("No, non credo.") == RobotReplyMood(expression: "neutral", gesture: "shake"))
        precondition(RobotReplyMood.from("Mi dispiace, non posso.") == RobotReplyMood(expression: "sad", gesture: nil) && RobotReplyMood.from("Come ti chiami?") == RobotReplyMood(expression: "neutral", gesture: "tilt") && RobotReplyMood.from(" ") == nil)
        print("PASS spoken timers and reply mood: same rules as the robot")

        let screenImage = Data((0..<(320 * 240 * 2)).map { UInt8($0 % 251) })
        let screenParts = RobotMediaPacket.screenPieces(frameID: 7, pixels: screenImage)
        precondition(screenParts.count == 5 && screenParts.allSatisfy { $0.count <= 32776 })
        precondition(screenParts.map { $0.dropFirst(8) }.reduce(Data(), +) == screenImage, "Pieces rebuild the whole image")
        precondition(screenParts[1].prefix(8) == Data([0, 0, 0, 7, 0, 0, 0x80, 0]), "Frame id and byte offset are big-endian")
        precondition((try? RobotMediaPacket(kind: 5, sequence: 1, width: 320, height: 240, payload: screenParts[4]).encoded()) != nil)
        precondition((try? RobotMediaPacket(kind: 5, sequence: 1, width: 320, height: 240, payload: Data([0, 0, 0, 1, 0, 2, 0x58, 0]) + Data(count: 4)).encoded()) == nil, "A piece past the end is rejected")
        print("PASS full-resolution screen image: 5 pieces of 32 KB, same layout as the robot camera")

        precondition(RobotFaceStyle.allCases.map(\.rawValue) == ["portrait", "white", "redhead", "curly"] && RobotFaceStyle.from("nope") == .portrait)
        precondition(RobotFaceStyle.curly.image("talk-open") == "Face-Curly-talk-open" && RobotFaceStyle.curly.title == "Riccia" && RobotFaceStyle.curly.smilesWhileListening)
        precondition(RobotFaceStyle.redhead.image("talk-open") == "Face-Red-talk-open" && !RobotFaceStyle.white.smilesWhileListening)
        let quietPCM = Data(count: 960), loudPCM = Data((0..<480).flatMap { i -> [UInt8] in let v = Int16(i % 2 == 0 ? 3000 : -3000); return [UInt8(truncatingIfNeeded: v), UInt8(truncatingIfNeeded: v >> 8)] })
        precondition(RobotVoiceProtocol.mouthOpenness(quietPCM) == 0 && RobotVoiceProtocol.mouthOpenness(loudPCM) == 1, "Mouth openness: silence closed, loud fully open")
        var mouthSmooth = RobotMouthSmoother(); _ = mouthSmooth.step(toward: 1, at: 0)
        let opened = mouthSmooth.step(toward: 1, at: 0.05); precondition(opened > 0.6 && opened < 1, "Opens in about 45 ms, not instantly")
        for i in 1...30 { _ = mouthSmooth.step(toward: 1, at: 0.05 + Double(i) / 60) }
        let closing = mouthSmooth.step(toward: 0, at: 0.6); precondition(closing > 0.3, "Closes a little slower than it opens")
        for i in 1...60 { _ = mouthSmooth.step(toward: .nan, at: 0.6 + Double(i) / 30) }; precondition(mouthSmooth.value == 0, "Invalid levels close the mouth")
        print("PASS face styles: same ids as relay and robot, image names per style")

        let closed = { (reason: String?, status: Int?) in RobotLiveClose.message(reason: reason, status: status, error: "Socket is not connected") }
        precondition(closed("session_expired", 101).contains("10 minuti") && closed("session_expired", 101).hasSuffix(RobotLiveClose.again))
        precondition(closed("robot_silent", 101).contains("Il robot non dà segnali") && closed("app_silent", 101).contains("L’iPhone non ha raggiunto"))
        precondition(closed("peer_disconnected", 101) == closed("peer_error", 101) && closed("peer_error", 101).contains("si ricollega da solo"))
        precondition(closed("command_timeout", 101) == closed("invalid_ack", 101) && closed("invalid_ack", 101).contains("non ha confermato"))
        precondition(closed("session_timeout", 101).contains("oppure"), "The relay published before 10 Nov gave one reason for two causes")
        precondition(closed("anything", 409).contains("Un’altra app") && closed(nil, 401).contains("Token non valido"), "A refused connection: status first")
        precondition(closed("invalid_media", 101) == "Il servizio ha chiuso il collegamento (invalid_media). \(RobotLiveClose.again)", "Other relay reasons are shown as they are")
        for odd in [nil, "", "Robot <b>", "a b", String(repeating: "a", count: 41), "città"] as [String?] { precondition(closed(odd, nil) == "Collegamento terminato: Socket is not connected", "No reason, or text that is not one of the relay's: the system's error") }
        precondition(![closed("session_expired", 101), closed("robot_silent", 101), closed("rate_limit", 101)].contains { $0.contains("Socket") }, "A known reason never shows the system's words")
        print("PASS Live close reasons: the relay's reason and a refused connection in plain words, the system's error only without one")

        // «Imitazione» as Looi (28 Nov 2026): Looi's own cases (tests/face-mimic.node.ts), a calm face from a real one.
        let calm = RobotFaceMeasure(mouthOpen: 0.02, mouthWidth: 0.87, smile: -0.085, eyeOpenLeft: 0.25, eyeOpenRight: 0.33, browLeft: 0.36, browRight: 0.36, browGap: 0.45, teeth: 0, confidence: 1)
        func face(_ change: (inout RobotFaceMeasure) -> Void) -> RobotFaceMeasure { var m = calm; change(&m); return m }
        func mimicRun(_ mimic: inout RobotFaceMimic, _ measures: [RobotFaceMeasure?], from start: Double = 0) -> [RobotMimicExpression] {
            var shown: [RobotMimicExpression] = []
            for (i, m) in measures.enumerated() { if let next = mimic.update(m, at: start + Double(i) * 0.1) { shown.append(next) } }
            return shown
        }
        func calibratedMimic() -> RobotFaceMimic { var mimic = RobotFaceMimic(); precondition(mimicRun(&mimic, Array(repeating: calm, count: 8)).isEmpty && !mimic.calibrating); return mimic }
        func shows(_ m: RobotFaceMeasure) -> [RobotMimicExpression] { var mimic = calibratedMimic(); return mimicRun(&mimic, Array(repeating: m, count: 5), from: 1) }
        var mimic = calibratedMimic()
        let smiling = face { $0.mouthWidth = 1.16; $0.smile = -0.012; $0.eyeOpenLeft = 0.158; $0.eyeOpenRight = 0.218 }
        precondition(mimicRun(&mimic, Array(repeating: smiling, count: 5) + Array(repeating: calm, count: 6), from: 1) == [.happy, .neutral], "a smile, then calm again")
        mimic = calibratedMimic(); precondition(mimicRun(&mimic, [face { $0.mouthOpen = 0.78 }, calm, calm, calm, calm], from: 1).isEmpty, "a grimace of a moment changes nothing")
        precondition(shows(face { $0.mouthOpen = 0.273; $0.mouthWidth = 1.28; $0.smile = -0.09; $0.eyeOpenLeft = 0.162; $0.eyeOpenRight = 0.221; $0.teeth = 0.4 }) == [.laugh])
        precondition(shows(face { $0.mouthOpen = 0.273; $0.mouthWidth = 1.28; $0.smile = -0.09; $0.eyeOpenLeft = 0.162; $0.eyeOpenRight = 0.221 }) == [.happy], "wide and a little open without teeth: someone talking")
        precondition(shows(face { $0.mouthOpen = 0.78; $0.mouthWidth = 0.97; $0.smile = -0.29 }) == [.yawn] && shows(face { $0.mouthOpen = 0.7; $0.eyeOpenLeft = 0.05; $0.eyeOpenRight = 0.06 }) == [.yawn])
        precondition(shows(face { $0.mouthOpen = 0.2; $0.smile = -0.2 }).isEmpty)
        let roar = face { $0.mouthOpen = 0.65; $0.mouthWidth = 0.89; $0.smile = -0.4 }
        precondition(shows(face { $0 = roar; $0.teeth = 0.45 }) == [.laugh] && shows(face { $0 = roar; $0.teeth = 0.05 }) == [.yawn], "wide open: the teeth tell a laugh from a yawn")
        precondition(shows(face { $0.mouthOpen = 0.7; $0.eyeOpenLeft = 0.05; $0.eyeOpenRight = 0.06; $0.teeth = 0.5 }) == [.laugh], "laughing with the eyes squeezed")
        precondition(shows(face { $0.mouthOpen = 0.6; $0.mouthWidth = 1.1; $0.smile = -0.02 }) == [.laugh] && shows(face { $0.mouthOpen = 0.6; $0.smile = 0 }) == [.laugh], "wide open and smiling, the teeth not seen (29 Nov 2026, the robot camera's small picture): a laugh, not a yawn")
        precondition(shows(face { $0.eyeOpenLeft = 0.1; $0.eyeOpenRight = 0.13 }) == [.eyesClosed] && shows(face { $0.eyeOpenLeft = 0.17; $0.eyeOpenRight = 0.22 }) == [.eyesClosed])
        precondition(shows(face { $0.eyeOpenLeft = 0.1 }) == [.winkLeft] && shows(face { $0.eyeOpenRight = 0.12 }) == [.winkRight])
        precondition(shows(face { $0.browLeft = 0.29; $0.browRight = 0.29; $0.smile = -0.12 }).isEmpty && shows(face { $0.smile = -0.2; $0.mouthOpen = 0.075 }).isEmpty, "frowns and a mouth turned down are not copied")
        precondition(shows(face { $0.browLeft = 0.45 }) == [.skeptical])
        mimic = RobotFaceMimic(); _ = mimicRun(&mimic, Array(repeating: face { $0.browLeft = 0.37; $0.browRight = 0.37 }, count: 8))
        precondition(mimicRun(&mimic, Array(repeating: face { $0.browLeft = 0.29; $0.browRight = 0.29 }, count: 40), from: 1).isEmpty)
        precondition(mimicRun(&mimic, Array(repeating: face { $0.browLeft = 0.29; $0.browRight = 0.29; $0.mouthWidth = 1.06; $0.smile = 0.01 }, count: 5), from: 6) == [.happy], "brows raised while learning do not block the smile")
        mimic = RobotFaceMimic(); let own = face { $0.mouthOpen = 0.17; $0.eyeOpenLeft = 0.15; $0.eyeOpenRight = 0.18 }
        precondition(mimicRun(&mimic, Array(repeating: own, count: 18)).isEmpty, "the reference is the face of who is looking")
        mimic = RobotFaceMimic(); let wideSmile = face { $0.mouthWidth = 1.2; $0.smile = -0.01 }
        precondition(mimicRun(&mimic, Array(repeating: wideSmile, count: 8) + Array(repeating: calm, count: 15) + Array(repeating: wideSmile, count: 5)) == [.happy], "smiling while learning, then smiling again")
        mimic = calibratedMimic(); precondition(mimicRun(&mimic, Array(repeating: face { $0.mouthWidth = 1.2 }, count: 5), from: 1) == [.happy])
        precondition(mimicRun(&mimic, Array(repeating: nil, count: 25), from: 1.5) == [.neutral] && mimic.calibrating, "no face for a while: calm, and learning again")
        precondition(RobotMimicExpression.allCases.map(\.rawValue) == ["neutral","happy","laugh","eyes_closed","wink_left","wink_right","yawn","skeptical"], "same names as the relay's MIMIC_EXPRESSIONS and the MOD")
        precondition(calm.mirrored.eyeOpenLeft == 0.33 && calm.mirrored.eyeOpenRight == 0.25, "the robot's picture is not mirrored: its sides change places")
        // The measures from Vision's points: a face tilted 20° measures as the same face straight.
        func ring(_ cx: Double, _ cy: Double, _ w: Double, _ h: Double) -> [CGPoint] { (0..<8).map { let a = Double($0) * .pi / 4; return CGPoint(x: cx + w / 2 * cos(a), y: cy + h / 2 * sin(a)) } }
        let straight: [[CGPoint]] = [ring(40, 60, 16, 5), ring(80, 60, 16, 5), ring(40, 70, 18, 3), ring(80, 70, 20, 3), ring(60, 30, 14, 4), ring(60, 31, 24, 10)]
        func turned(_ points: [CGPoint], _ angle: Double) -> [CGPoint] { points.map { CGPoint(x: 60 + ($0.x - 60) * cos(angle) - ($0.y - 50) * sin(angle), y: 50 + ($0.x - 60) * sin(angle) + ($0.y - 50) * cos(angle)) } }
        let measured = { (r: [[CGPoint]]) in RobotFaceMeasure.of(eyeA: r[0], eyeB: r[1], browA: r[2], browB: r[3], innerLips: r[4], outerLips: r[5], confidence: 1, teeth: { 0.5 })! }
        let level = measured(straight), tilted = measured(straight.map { turned($0, 0.35) })
        precondition(abs(level.mouthOpen - 0.1) < 0.001 && abs(level.mouthWidth - 0.6) < 0.001 && abs(level.eyeOpenLeft - 5.0 / 16) < 0.001 && abs(level.browRight - 0.25) < 0.001 && level.teeth == 0.5)
        precondition([\RobotFaceMeasure.mouthOpen, \.mouthWidth, \.smile, \.eyeOpenLeft, \.eyeOpenRight, \.browLeft, \.browRight, \.browGap].allSatisfy { abs(level[keyPath: $0] - tilted[keyPath: $0]) < 0.01 }, "a tilted head changes nothing")
        precondition(measured([straight[1], straight[0], straight[3], straight[2], straight[4], straight[5]]).browRight == level.browRight, "sides from the picture, not from Vision's names")
        precondition(RobotFaceMeasure.of(eyeA: [], eyeB: straight[1], browA: straight[2], browB: straight[3], innerLips: straight[4], outerLips: straight[5], confidence: 1, teeth: { 1 }) == nil)
        precondition(measured(straight.enumerated().map { $0.offset == 4 ? ring(60, 30, 14, 2) : $0.element }).teeth == 0, "a closed mouth: no teeth asked")
        // Teeth: white points inside the open mouth of a skin-coloured face; a dark mouth has none.
        let lips = ring(60, 30, 20, 8).map { CGPoint(x: $0.x, y: $0.y) }, faceBox = CGRect(x: 30, y: 10, width: 60, height: 80)
        let skinTone = (200.0, 150.0, 120.0)
        let teethShown = RobotFaceMeasure.teeth(innerLips: lips, face: faceBox, height: 120) { x, y in (120 - 1 - y) > 26 && (120 - 1 - y) < 34 && x > 52 && x < 68 ? (235, 232, 228) : skinTone }
        let darkMouth = RobotFaceMeasure.teeth(innerLips: lips, face: faceBox, height: 120) { x, y in (120 - 1 - y) > 26 && (120 - 1 - y) < 34 && x > 52 && x < 68 ? (40, 20, 20) : skinTone }
        precondition(teethShown > 0.5 && darkMouth == 0, "teeth \(teethShown), dark \(darkMouth)")
        precondition(RobotFaceMeasure.teeth(innerLips: ring(60, 30, 4, 2), face: faceBox, height: 120) { _, _ in (255, 255, 255) } == 0, "too few points inside")
        print("PASS imitation as Looi: the calm face first, smile, laugh with the teeth, yawn, eyes closed, wink on its side, one brow up; measures straightened along the eyes")

        let wifi = RobotWiFiBluetooth.payload(ssid: "Casa Ada’s", password: "pàssword-123")!
        let pieces = RobotWiFiBluetooth.chunks(wifi)
        precondition(pieces.allSatisfy { $0.count <= 60 && String(data: $0, encoding: .utf8) != nil }, "Every BLE write must be valid UTF-8 on its own")
        precondition(pieces.reduce(Data(), +) == wifi)
        let wifiBatch = try! JSONSerialization.jsonObject(with: wifi) as! [String: [String: String]]
        precondition(wifiBatch == ["_batch": ["wifi.ssid": "Casa Ada’s", "wifi.password": "pàssword-123"]])
        precondition(RobotWiFiBluetooth.notification(Data("{\"prop\":\"wifi.ssid\",\"value\":\"Casa\"}".utf8))! == ("wifi.ssid", "Casa"))
        precondition(RobotWiFiBluetooth.notification(Data("{\"prop\":\"tts.volume\",\"value\":3}".utf8)) == nil)
        precondition(RobotWiFiBluetooth.secret(Data("{\"prop\":\"wifi.password\",\"value\":\"\",\"secret\":true,\"set\":true,\"saved\":true}".utf8))! == ("wifi.password", true), "the robot confirms a password without sending it back")
        precondition(RobotWiFiBluetooth.secret(Data("{\"prop\":\"wifi.password\",\"value\":\"\",\"secret\":true,\"set\":true}".utf8))! == ("wifi.password", false), "its first report is not a confirmation")
        precondition(RobotWiFiBluetooth.secret(Data("{\"prop\":\"wifi.ssid\",\"value\":\"Casa\"}".utf8)) == nil && RobotWiFiBluetooth.secret(Data("{\"prop\":\"ai.token\",\"value\":\"\",\"secret\":true,\"saved\":true}".utf8)) == nil, "only the Wi-Fi's secret counts")
        print("PASS Wi-Fi Bluetooth payload: upstream batch format, 60-byte UTF-8-safe chunks, robot confirmations")
    }
}
