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

    @Test(arguments: [100.0, 60000, .nan])
    func balanceOutsideTheDecoderRangeIsRejected(_ kelvin: Double) throws {
        var stock = try FilmStock.bundled(named: "tungsten-500")
        stock.colorBalanceKelvin = kelvin
        #expect {
            try FilmModel(stock: stock)
        } throws: { error in
            guard case .invalidStock(let reason) = error as? EmulsionError else { return false }
            return reason.contains("color balance")
        }
    }

    /// The halation green share is the tungsten stock's own (0.03, Tungsten 800 only); the default stock keeps the
    /// engine's 0.1, and the kernel's k follows the stock (MOV-148).
    @Test func halationGreenShareFollowsTheStock() {
        #expect(FilmLook.stock.halationGreenShare == 0.1)
        #expect(FilmLook.tungstenStock.halationGreenShare == 0.03)
        for (model, share) in [(FilmLook.stock, 0.1), (FilmLook.tungstenStock, 0.03)] {
            let k = Halation.kernelArguments(for: model, amount: 1, backing: .unbacked)[0]
            #expect(abs(k.y / k.x - share) < 1e-12)
        }
    }

    @Test(arguments: [-0.01, 1.01, .nan])
    func greenShareOutsideZeroToOneIsRejected(_ share: Double) throws {
        var stock = try FilmStock.bundled(named: "tungsten-500")
        stock.halationGreenShare = share
        #expect {
            try FilmModel(stock: stock)
        } throws: { error in
            guard case .invalidStock(let reason) = error as? EmulsionError else { return false }
            return reason.contains("green share")
        }
    }

    /// The default stock file has no balance key, so its bytes are what they were before the field existed.
    @Test func defaultStockFileHasNoBalanceKey() throws {
        let text = String(decoding: try FilmStock.bundledFile(named: "emulsion-default"), as: UTF8.self)
        #expect(!text.contains("colorBalanceKelvin"))
    }
}
