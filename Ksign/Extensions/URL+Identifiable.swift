//
//  URL+Identifiable.swift
//  Ksign
//
//  Moved here from the removed Files tab.
//

import Foundation

extension URL: Identifiable {
	public var id: String { self.absoluteString }
}
