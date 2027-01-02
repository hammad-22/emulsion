# Third-party notices

Emulsion is AGPL-3.0-only (see [LICENSE](LICENSE) and [NOTICE](NOTICE)). This file lists the outside code, data and tools it uses, and the terms each came with. Last audited 29 December 2026 (MOV-14).

**Rule:** no third-party copyleft code or data (GPL, AGPL, LGPL, CC BY-SA). Anything taken from outside is added here in the same pull request.

## In the apps

The apps link only Apple's system frameworks. There are no third-party packages, fonts, icons or binary libraries. These short pieces of the engine come from published code or a published specification:

| What | Where | Source | Terms |
| --- | --- | --- | --- |
| "Hash without Sine" (`hash12`, `hash32`), changed: our own seeding, `hash32`'s three multipliers in both, output scaled to −1…1 | `Packages/EmulsionCore/Kernels/SeededHash.h`, `digicamHash3` in `Digicam.ci.metal` | David Hoskins, [shadertoy.com/view/4djSRW](https://www.shadertoy.com/view/4djSRW) | MIT, [text below](#mit-hash-without-sine) |
| OKLab conversion | `toLab` and `fromLab` in `Emulsion.ci.metal`, `OKLab.swift` | Björn Ottosson, [A perceptual color space for image processing](https://bottosson.github.io/posts/oklab/) | Public domain; the author also offers MIT |
| Reference Gamut Compression curve, changed: applied to OKLab chroma relative to the Display P3 boundary, with our own threshold and limit | `compressDistance` in `Emulsion.ci.metal`, `OutputGamut.swift` | Academy Color Encoding System, [Reference Gamut Compression specification](https://docs.acescentral.com/rgc/specification/) | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) |
| `pcg4d` integer hash | `Emulsion.ci.metal`, `LightLeak.swift` | Mark Jarzynski and Marc Olano, [Hash Functions for GPU Rendering](https://www.jcgt.org/published/0009/03/02/), JCGT 9(3), 2020 | The paper is CC BY-ND 3.0; no separate license for the code was found |
| SplitMix64 random generator | `SplitMix64.swift`, `SimulatedSensor.swift` | Steele, Lea and Flood, 2014; reference sequence from Sebastiano Vigna's [splitmix64.c](https://prng.di.unimi.it/splitmix64.c) | Public domain dedication |

## Film and camera data

- **Film and paper.** The bundled negatives and photo paper hold model parameters fitted to this project's own readings of Eastman Kodak and Kodak Alaris data sheets (H-1-5207, H-1-5219, E-4070). The cinema print's shape and dyes are hand-tuned. The black-and-white test film and paper (`MonochromeFilmTests.swift`) are fitted the same way to Kodak Alaris F-4043 and Ilford's Multigrade RC sheet. `StockData` also describes our tracing of H-1-2383. The data sheets and the traced curves are not in the current files. See [NOTICE](NOTICE) and [docs/STOCK-DATA.md](docs/STOCK-DATA.md).
- **Standards tables** (ISO 5-3, SMPTE ST 2065-2, SMPTE RP 180) are not included. `standards-manifest.json` only names them and gives their SHA-256.
- **Camera log curves and gamuts** are formulas and constants from each maker's published documents: Apple, Sony, ARRI, Panasonic, Blackmagic Design, the Academy and the ITU. Sources: [docs/CONSTANTS.md](docs/CONSTANTS.md).
- **CIE observer.** The engine uses the analytic fit of Wyman, Sloan and Shirley (JCGT 2(2), 2013), so no CIE table is included.

## Images

| What | Source | Terms |
| --- | --- | --- |
| `Tests/EmulsionCoreTests/Scenes/*.tiff` and the goldens rendered from them | [raw.pixls.us](https://raw.pixls.us), ids 4264 and 7751; see `Scenes/PROVENANCE.md` | CC0 |
| The other goldens and test fixtures | Synthetic, made by this repository; the `chart24*` and `skin-like*` goldens use the chart values under "Test references" | This project's |
| The sample photos in `EmulsionKit` | Synthetic, made by `Tools/make-sample-photos.swift` | This project's |

The figures in `Tools/highlight-truth` were measured on [Poly Haven](https://polyhaven.com/license) HDRIs (CC0). The HDRIs are not included.

## Test references

| What | Source | Terms |
| --- | --- | --- |
| `delta-e.json`, `input-transforms.json`, `video-signal.json`, the chart patches in `SceneFixtures.swift`, and the expected values credited to it in `LookMatchingTests.swift` and `DNGColorMetadataTests.swift` | Computed with colour-science 0.4.7, including its "ColorChecker 2005" dataset | BSD-3-Clause, [text below](#bsd-3-clause-colour-science) |
| The 34 CIEDE2000 test pairs | Sharma, Wu and Dalal, Color Research & Application 30(1), 2005 | Published test data, cited |
| `ssim.json` | Computed with scikit-image 0.26.0 on formulas from this repository | BSD-3-Clause tool; its code is not included |

## Development tools

Installed or run separately. None of them is included in this repository or the apps.

| Tool | Used by | License |
| --- | --- | --- |
| colour-science 0.4.7 | `Tools/color-references` | BSD-3-Clause |
| NumPy 2.5.4 | all the Python tools with a `requirements.txt` | BSD-3-Clause, with parts under 0BSD, MIT, Zlib and CC0-1.0 |
| SciPy 1.18.1 | `Tools/color-references`, `Tools/stock-digitizing` | BSD-3-Clause |
| scikit-image 0.26.0 | `Tools/color-references` | BSD-3-Clause |
| Pillow 13.0.0 | `Tools/stock-digitizing` | MIT-CMU |
| Matplotlib 3.11.2 | `Tools/stock-digitizing` | Matplotlib License (PSF style) |
| poppler (`pdfimages`, `pdftotext`, `pdftocairo`) | `Tools/stock-digitizing`, as separate programs | GPL |
| `actions/checkout` v4, `actions/upload-artifact` v4, pinned by commit | CI | MIT |

The code review instructions in `.agents/skills/swift-review` credit two MIT-licensed agent skills for ideas: [SwiftUI Agent Skill](https://github.com/twostraws/SwiftUI-Agent-Skill) by Paul Hudson and [Swift Concurrency Agent Skill](https://github.com/AvdLee/Swift-Concurrency-Agent-Skill) by Antoine van der Lee.

## Papers

The engine's methods are written from papers and standards, cited in the code where they are used. The main ones are listed in [docs/FILM-THEORY.md](docs/FILM-THEORY.md), [docs/CONSTANTS.md](docs/CONSTANTS.md) and [docs/RESEARCH.md](docs/RESEARCH.md).

The code of two GPL projects in the same field, spektrafilm (formerly agx-emulsion) and the IPOL film grain code by Newson and others, is off limits to contributors: it is not to be read, copied or ported.

## License texts

### MIT: Hash without Sine

Copyright (c) 2014 David Hoskins.

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

### BSD-3-Clause: colour-science

Copyright 2013 Colour Developers

Redistribution and use in source and binary forms, with or without modification, are permitted provided that the following conditions are met:

1. Redistributions of source code must retain the above copyright notice, this list of conditions and the following disclaimer.

2. Redistributions in binary form must reproduce the above copyright notice, this list of conditions and the following disclaimer in the documentation and/or other materials provided with the distribution.

3. Neither the name of the copyright holder nor the names of its contributors may be used to endorse or promote products derived from this software without specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS “AS IS” AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE
