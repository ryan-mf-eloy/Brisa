import Foundation

#if canImport(UniformTypeIdentifiers)
    import UniformTypeIdentifiers
#endif

/// What a thing is for the person, in the words of the filter of the search.
public enum Genre: String, CaseIterable, Sendable, Identifiable {
    case all = "All"
    case apps = "Apps"
    case folders = "Folders"
    case documents = "Documents"
    case images = "Images"
    case video = "Video"
    case audio = "Audio"
    case archives = "Archives"
    case others = "Others"
    public var id: Self { self }

    static let endings: [Genre: String] = [
        .documents: """
            pdf doc docx docm dot dotx odt rtf rtfd txt text md markdown tex pages xls xlsx xlsm xlsb ods csv tsv numbers ppt \
            pptx pptm pps ppsx odp key epub mobi azw azw3 ibooks log xml json yaml yml html htm webarchive eml emlx msg vcf ics \
            swift c h m mm cpp hpp cs java kt js jsx ts tsx py rb go rs php sh zsh sql css scss ipynb sketch fig psd ai indd \
            xd dwg dxf srt sub
            """,
        .images: """
            jpg jpeg jpe png gif heic heif heics tif tiff bmp webp avif svg ico icns raw dng cr2 cr3 nef arw orf rw2 raf pef eps \
            jp2 tga hdr exr photoslibrary photolibrary
            """,
        .video: """
            mov mp4 m4v mkv avi wmv flv webm mpg mpeg m2v 3gp 3g2 ts mts m2ts vob ogv divx braw r3d mxf prproj imovielibrary \
            imovieproject fcpbundle fcpxml
            """,
        .audio: """
            mp3 m4a m4b m4p m4r aac wav aif aiff aifc flac alac ogg oga opus wma mid midi caf amr ape band logicx musiclibrary \
            als cpr
            """,
        .archives: """
            zip dmg pkg mpkg rar 7z tar gz tgz bz2 tbz xz txz zst iso img cdr sparseimage sparsebundle jar war xip cab deb rpm \
            lz lzma lz4 z sit sitx ipa apk msi exe ova ovf crx whl
            """,
    ]
    private static let table: [String: Genre] = {
        var table = [String: Genre]()
        for (genre, words) in endings {
            for word in words.split(whereSeparator: \.isWhitespace) { table[String(word)] = genre }
        }
        // The same three letters name a video of a camera and a program. The program is what a person looks for by name.
        table["ts"] = .documents
        return table
    }()

    /// - Parameter kind: an app and a folder are what they are, whatever the name ends in.
    public static func of(_ name: String, _ kind: Kind) -> Genre {
        switch kind {
        case .application: return .apps
        case .directory: return .folders
        case .file, .package:
            let ending = (name as NSString).pathExtension.lowercased()
            guard !ending.isEmpty else { return .others }
            return table[ending] ?? system(ending)
        }
    }

    /// What macOS knows about an ending that is not in the list.
    private static func system(_ ending: String) -> Genre {
        #if canImport(UniformTypeIdentifiers)
            guard let type = UTType(filenameExtension: ending) else { return .others }
            let families: [(UTType, Genre)] = [
                (.image, .images), (.audio, .audio), (.movie, .video), (.archive, .archives), (.diskImage, .archives),
                (.text, .documents), (.presentation, .documents), (.spreadsheet, .documents), (.pdf, .documents),
            ]
            return families.first { type.conforms(to: $0.0) }?.1 ?? .others
        #else
            return .others
        #endif
    }
}
