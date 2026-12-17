//
//  TabEnum.swift
//  feather
//
//  Created by samara on 22.03.2025.
//

import SwiftUI
import NimbleViews

enum TabEnum: String, CaseIterable, Hashable {
    case appletv
	case sources
	case library
	case settings
	case certificates
	case appstore
    case downloader
	case browser
	var title: String {
		switch self {
        case .appletv:      return .localized("Apple TV")
		case .sources:     	return .localized("Sources")
		case .library: 		return .localized("Library")
		case .settings: 	return .localized("Settings")
		case .certificates:	return .localized("Certificates")
		case .appstore: 	return .localized("App Store")
        case .downloader:   return .localized("Downloads")
		case .browser:      return .localized("Browser")
		}
	}
	
	var icon: String {
		switch self {
        case .appletv:      return "appletv.fill"
		case .sources: 		return "globe.desk"
		case .library: 		return "square.grid.2x2"
		case .settings: 	return "gearshape.2"
		case .certificates: return "person.text.rectangle"
		case .appstore: 	return "plus.app.fill"
        case .downloader:    return "square.and.arrow.down.fill"
		case .browser:      return "safari"
		}
	}
	
	@ViewBuilder
	static func view(for tab: TabEnum) -> some View {
		switch tab {
        case .appletv: AppleTVView()
		case .sources: SourcesView()
		case .library: LibraryView()
		case .settings: SettingsView()
		case .certificates: NBNavigationView(.localized("Certificates")) { CertificatesView() }
		case .appstore: AppstoreView()
        case .downloader: DownloaderView()
		case .browser: BrowserView()
		}
	}
	
	static var defaultTabs: [TabEnum] {
		return [
            .appletv,
            .library,
            .appstore,
            .browser,
			.settings,
		]
	}
	
	static var customizableTabs: [TabEnum] {
		return [
			.certificates
		]
	}
}
