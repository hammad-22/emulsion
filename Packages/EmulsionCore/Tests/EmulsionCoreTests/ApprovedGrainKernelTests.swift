import Foundation
import Testing

/// `printGrain`, the approved looks' grain, is textually what it was before the lab build's kernel existed (MOV-179):
/// `PRINT_GRAIN_BODY` expanded with `printGrain`'s own arguments, whitespace aside, is the base branch's body, and the
/// helper and constants it reads are unchanged. Reads the kernel source, so it needs no GPU or Metal toolchain.
struct ApprovedGrainKernelTests {
    static let kernelURL = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: "Kernels/Emulsion.ci.metal")
    static let printGrainPrefix = #"extern "C" float4 printGrain("#
    static let macroName = "PRINT_GRAIN_BODY"

    // The approved text, captured byte for byte (git show, sed) from the base branch's pristine kernel (69d8b69, PR B's
    // head: the seeded hash moved to SeededHash.h as `seededHash`, the 1.9 gain and the tone's numbers became named
    // constants, and the cell size is no longer floored in the kernel). Whenever this code is merged onto a base whose
    // `printGrain` differs, re-capture it from that base's kernel BEFORE merging. Never edit it to make the test pass.
    static let approvedSignature =
        #"extern "C" float4 printGrain(coreimage::sample_t sample, float4 params, coreimage::destination dest)"#
    static let approvedBody = """
            float a=sample.a;
            float3 rgb=sample.rgb/max(a,1e-6);
            float Y=max(lumaSRGB(rgb),0.0);
            float L=pow(Y,1.0/3.0);
            float2 p=dest.coord()/params.y;
            float seed=params.z;
            float fine=(grainValueNoise(p,seed,0.0)+.5*grainValueNoise(p*2.03+17.0,seed,1.7))*printGrainNoiseGain;
            float coarse=printGrainCoarseWeight*printGrainNoiseGain*grainValueNoise(p*printGrainCoarseScale+53.0,seed,2.9);
            float h=seededHash(floor(dest.coord()),seed,5.3)*.5+.5;
            float speck=(printGrainSpeckBase+printGrainSpeckSpread*h*h)*printGrainSpeckNorm;
            float unit=printGrainStrength*params.w*printGrainTone(L);
            float n=(params.x*fine+min(params.x,printGrainCoarseKnee)*coarse)*printGrainCoarseNorm*speck;
            float3 m=float3(grainValueNoise(p+41.0,seed,0.0),grainValueNoise(p+83.0,seed,0.0),grainValueNoise(p+127.0,seed,0.0))*printGrainNoiseGain;
            float3 color=(m-(m.x+m.y+m.z)/3.0)*printGrainColorHint*params.x;
            float3 Lc=max(L+unit*(n+color),0.0);
            float3 ratio=Y>1e-7 ? pow(Lc/max(L,1e-4),float3(3.0)) : float3(1.0);
            return float4(rgb*ratio*a,a);
        """
    static let approvedTone = """
            return smoothstep(printGrainToneRise.x,printGrainToneRise.y,L)
                  *(printGrainTonePeak-printGrainToneFallDepth*smoothstep(printGrainToneFall.x,printGrainToneFall.y,L))
                  *(1.0-smoothstep(printGrainToneTop.x,printGrainToneTop.y,L));
        """
    static let approvedConstants = [
        "constant float printGrainCoarseScale=1.0/1.7, printGrainCoarseWeight=0.7;",
        "constant float printGrainCoarseNorm=0.847;",
        "constant float printGrainCoarseKnee=0.45;",
        "constant float printGrainSpeckBase=0.55, printGrainSpeckSpread=0.9, printGrainSpeckNorm=1.122;",
        "constant float printGrainColorHint=0.12;",
        "constant float printGrainStrength=0.045;",
        "constant float printGrainNoiseGain=1.9;",
        "constant float2 printGrainToneRise=float2(.03,.25), printGrainToneFall=float2(.45,.92), printGrainToneTop=float2(.85,1.0);",
        "constant float printGrainTonePeak=1.1, printGrainToneFallDepth=.6;",
    ]

    @Test func printGrainIsTheApprovedText() throws {
        let kernel = try String(contentsOf: Self.kernelURL, encoding: .utf8)
        #expect(Self.stripped(try Self.function(Self.printGrainPrefix, in: kernel).signature) == Self.stripped(Self.approvedSignature))
        #expect(Self.stripped(try Self.expandedPrintGrainBody(kernel)) == Self.stripped(Self.approvedBody))
    }

    @Test func theToneAndConstantsPrintGrainReadsAreTheApprovedText() throws {
        let kernel = try String(contentsOf: Self.kernelURL, encoding: .utf8)
        #expect(Self.stripped(try Self.function("float printGrainTone(", in: kernel).body) == Self.stripped(Self.approvedTone))
        let constants = Set(
            kernel.split(separator: "\n").filter { $0.hasPrefix("constant float") && $0.contains(" printGrain") }
                .map { Self.stripped($0) })
        for constant in Self.approvedConstants { #expect(constants.contains(Self.stripped(constant)), "\(constant)") }
    }

    /// The guard itself: a changed argument of `printGrain`'s macro use, or a changed token of the macro, fails it.
    @Test(arguments: [
        ("printGrainCoarseKnee, printGrainCoarseNorm,", "0.46, printGrainCoarseNorm,"),
        ("*COARSE_NORM*speck;", "*COARSE_NORM*speck*1.0;"),
    ])
    func aChangedTokenIsCaught(change: (from: String, to: String)) throws {
        let kernel = try String(contentsOf: Self.kernelURL, encoding: .utf8)
        #expect(kernel.contains(change.from))
        let changed = kernel.replacing(change.from, with: change.to, maxReplacements: 1)
        #expect(Self.stripped(try Self.expandedPrintGrainBody(changed)) != Self.stripped(Self.approvedBody))
    }

    struct KernelTextError: Error, CustomStringConvertible {
        let description: String
    }

    static func stripped(_ text: some StringProtocol) -> String { String(text.filter { !$0.isWhitespace }) }

    /// `printGrain`'s body with the macro expanded as the preprocessor does: each parameter, as a whole identifier,
    /// replaced by the use's argument.
    static func expandedPrintGrainBody(_ kernel: String) throws -> String {
        let body = Array(try function(printGrainPrefix, in: kernel).body)
        guard let use = index(of: macroName + "(", in: body) else { return String(body) }
        let (inner, end) = try enclosed(body, at: use + macroName.count, "(", ")")
        let (parameters, macroBody) = try macro(macroName, in: kernel)
        let values = arguments(inner)
        guard values.count == parameters.count else {
            throw KernelTextError(description: "\(values.count) arguments for \(parameters.count) parameters")
        }
        let expansion = substituting(Dictionary(uniqueKeysWithValues: zip(parameters, values)), in: macroBody)
        return String(body[..<use]) + expansion + String(body[end...])
    }

    /// The text of the function starting `signaturePrefix` up to its brace, and between its braces.
    static func function(_ signaturePrefix: String, in kernel: String) throws -> (signature: String, body: String) {
        let text = Array(kernel)
        guard let start = index(of: signaturePrefix, in: text), let brace = text[start...].firstIndex(of: "{") else {
            throw KernelTextError(description: "no \(signaturePrefix)")
        }
        return (String(text[start..<brace]), String(try enclosed(text, at: brace, "{", "}").inner))
    }

    /// A `#define`d macro's parameters and body, its line continuations joined.
    static func macro(_ name: String, in kernel: String) throws -> (parameters: [String], body: String) {
        let lines = kernel.split(separator: "\n", omittingEmptySubsequences: false)
        guard let first = lines.firstIndex(where: { $0.hasPrefix("#define \(name)(") }) else {
            throw KernelTextError(description: "no #define \(name)")
        }
        var joined = ""
        for line in lines[first...] {
            let trimmed = String(line.reversed().drop(while: \.isWhitespace).reversed())
            guard trimmed.hasSuffix("\\") else {
                joined += trimmed
                break
            }
            joined += trimmed.dropLast() + " "
        }
        let text = Array(joined)
        let (inner, end) = try enclosed(text, at: "#define \(name)".count, "(", ")")
        return (arguments(inner), String(text[end...]))
    }

    /// The text inside the bracket at `open` and the index after its match.
    static func enclosed(
        _ text: [Character], at open: Int, _ opening: Character, _ closing: Character
    ) throws -> (inner: ArraySlice<Character>, end: Int) {
        guard open < text.count, text[open] == opening else { throw KernelTextError(description: "no \(opening) at \(open)") }
        var depth = 0
        for i in open..<text.count {
            if text[i] == opening {
                depth += 1
            } else if text[i] == closing {
                depth -= 1
                if depth == 0 { return (text[(open + 1)..<i], i + 1) }
            }
        }
        throw KernelTextError(description: "unbalanced \(opening)")
    }

    static func index(of needle: String, in text: [Character]) -> Int? {
        let needle = Array(needle)
        guard needle.count <= text.count else { return nil }
        return (0...(text.count - needle.count)).first { text[$0..<($0 + needle.count)].elementsEqual(needle) }
    }

    /// Comma-separated arguments at the top level of the parentheses.
    static func arguments(_ inner: ArraySlice<Character>) -> [String] {
        var (arguments, current, depth) = ([String](), "", 0)
        for character in inner {
            if character == "(" { depth += 1 } else if character == ")" { depth -= 1 }
            if character == ",", depth == 0 {
                arguments.append(current.trimmingCharacters(in: .whitespacesAndNewlines))
                current = ""
            } else {
                current.append(character)
            }
        }
        arguments.append(current.trimmingCharacters(in: .whitespacesAndNewlines))
        return arguments
    }

    /// `text` with every whole identifier that is a key of `replacements` replaced; a token starting with a digit is a
    /// number, never an identifier.
    static func substituting(_ replacements: [String: String], in text: String) -> String {
        var (result, token) = ("", "")
        func endToken() {
            let isIdentifier = token.first.map { $0.isLetter || $0 == "_" } ?? false
            result += isIdentifier ? replacements[token] ?? token : token
            token = ""
        }
        for character in text {
            if character.isLetter || character.isNumber || character == "_" {
                token.append(character)
            } else {
                endToken()
                result.append(character)
            }
        }
        endToken()
        return result
    }
}
