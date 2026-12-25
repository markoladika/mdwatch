import Foundation
import MDCore

// Bytes <-> text, keeping the encoding a file was found in so a save writes it back the
// same way.

enum TextCodec {

    static func decode(_ data: Data) throws -> (text: String, encoding: UInt) {
        let hasUTF16BOM = data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF])
        if hasUTF16BOM, let text = String(data: data, encoding: .utf16) {
            return (text, String.Encoding.utf16.rawValue)
        }
        // A NUL byte in a Markdown file means it is not text — or it is the stale,
        // zero-padded view a network share hands out after the file changed on the server.
        // Either way, showing it (and later saving it) would corrupt the file.
        guard !data.contains(0) else {
            throw FileSystemError.unreadable("This file's contents are not text right now. If it lives on a network drive, the drive is showing stale data.")
        }
        if let text = String(data: data, encoding: .utf8) {
            return (text, String.Encoding.utf8.rawValue)
        }
        var converted: NSString?
        let guess = NSString.stringEncoding(for: data, encodingOptions: nil,
                                            convertedString: &converted, usedLossyConversion: nil)
        if guess != 0, let converted { return (converted as String, guess) }
        throw FileSystemError.unreadable("This file is not in a text encoding MDWatch can read.")
    }

    static func encode(_ text: String, encoding: UInt) throws -> Data {
        if let data = text.data(using: String.Encoding(rawValue: encoding)) { return data }
        // The edit added a character the original encoding cannot hold.
        guard let data = text.data(using: .utf8) else {
            throw FileSystemError.unreadable("The text could not be encoded.")
        }
        return data
    }
}
