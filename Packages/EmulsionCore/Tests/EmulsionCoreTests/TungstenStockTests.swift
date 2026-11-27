import Foundation
import Testing

@testable import EmulsionCore

/// The tungsten stock and the film colour balance (MOV-148).
struct TungstenStockTests {
    @Test func bundledStocksLoadWithTheirBalance() throws {
        #expect(FilmLook.tungstenStock.colorBalanceKelvin == 3200)
        #expect(FilmLook.stock.colorBalanceKelvin == nil)
        #expect(FilmStockChoice.standard.model == FilmLook.stock)
        #expect(FilmStockChoice.tungsten.model != FilmLook.stock)
        let file = try FilmStock.bundled(named: "tungsten-500")
        #expect(try FilmStock(data: file.encoded()) == file)
    }

    /// A RAW photo develops at the film's balance unless the user set a white balance; a daylight stock as shot.
    @Test func developWhiteBalanceFollowsTheStock() {
        var a = Adjustments()
        #expect(a.developWhiteBalance == nil)
        a.stock = .tungsten
        #expect(a.developWhiteBalance == CameraWhiteBalance(temperature: 3200, tint: 0))
        let daylight = CameraWhiteBalance(temperature: 5600, tint: 3)
        a.whiteBalance = daylight
        #expect(a.developWhiteBalance == daylight)
    }

    /// The digicam process has no film stock, so a digicam edit that carries the tungsten stock (a format-3 recipe can)
    /// still develops as shot, or at the user's white balance.
    @Test func digicamDevelopsWithoutTheFilmBalance() {
        var a = Adjustments()
        a.process = .digicam
        a.stock = .tungsten
        #expect(a.filmWhiteBalance == nil)
        #expect(a.developWhiteBalance == nil)
        let user = CameraWhiteBalance(temperature: 5600, tint: 3)
        a.whiteBalance = user
        #expect(a.developWhiteBalance == user)
    }

    /// Both bundled stocks use the engine's halation green share (matched to the film rim's hue); a stock that sets
    /// one gets its own, and the kernel's k follows it.
    @Test func halationGreenShareFollowsTheStock() throws {
        #expect(FilmLook.stock.halationGreenShare == Halation.defaultGreenShare)
        #expect(FilmLook.tungstenStock.halationGreenShare == Halation.defaultGreenShare)
        var file = try FilmStock.bundled(named: "tungsten-500")
        file.rendering.halationGreenShare = 0.2
        let model = try FilmModel(stock: file)
        for (model, share) in [(FilmLook.stock, Halation.defaultGreenShare), (model, 0.2)] {
            let k = Halation.kernelArguments(for: model, amount: 1, backing: .unbacked)[0]
            #expect(abs(k.y / k.x - share) < 1e-12)
        }
    }

    /// The default stock file has no balance key, so its bytes are what they were before the field existed.
    @Test func defaultStockFileHasNoBalanceKey() throws {
        let text = String(decoding: try FilmStock.bundledFile(named: "emulsion-default"), as: UTF8.self)
        #expect(!text.contains("colorBalanceKelvin"))
    }
}
