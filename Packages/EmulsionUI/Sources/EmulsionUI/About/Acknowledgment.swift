import Foundation

/// Outside work inside the apps, from "In the apps" in THIRD_PARTY_NOTICES.md. A test keeps the two in step.
struct Acknowledgment: Identifiable {
    let title: String
    let credit: String
    var isChanged = false
    let terms: LocalizedStringResource
    let source: URL?
    var licenseText: String?
    var id: String { title }

    static let all = [
        Acknowledgment(
            title: "Hash without Sine", credit: "David Hoskins", isChanged: true, terms: "MIT License",
            source: URL(string: "https://www.shadertoy.com/view/4djSRW"), licenseText: hashWithoutSineLicense),
        Acknowledgment(
            title: "OKLab", credit: "Björn Ottosson", terms: "Public domain",
            source: URL(string: "https://bottosson.github.io/posts/oklab/")),
        Acknowledgment(
            title: "Reference Gamut Compression", credit: "Academy Color Encoding System", isChanged: true,
            terms: "CC BY 4.0 (creativecommons.org/licenses/by/4.0)",
            source: URL(string: "https://docs.acescentral.com/rgc/specification/")),
        Acknowledgment(
            title: "pcg4d", credit: "Mark Jarzynski and Marc Olano, Hash Functions for GPU Rendering, 2020",
            terms: "Published in a CC BY-ND 3.0 paper; no separate license for the code was found",
            source: URL(string: "https://www.jcgt.org/published/0009/03/02/")),
        Acknowledgment(
            title: "SplitMix64", credit: "Steele, Lea and Flood, 2014; Sebastiano Vigna",
            terms: "Public domain", source: URL(string: "https://prng.di.unimi.it/splitmix64.c")),
    ]
}

private let hashWithoutSineLicense = """
    Copyright (c) 2014 David Hoskins.

    Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated \
    documentation files (the "Software"), to deal in the Software without restriction, including without limitation the \
    rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit \
    persons to whom the Software is furnished to do so, subject to the following conditions:

    The above copyright notice and this permission notice shall be included in all copies or substantial portions of the \
    Software.

    THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE \
    WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR \
    COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR \
    OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
    """
