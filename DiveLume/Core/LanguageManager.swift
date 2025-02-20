//
//  LanguageManager.swift
//  DiveLume
//
//  Created by GuangBao Xu on 2025/2/20.
//

import SwiftUI
import Combine

class LanguageManager: ObservableObject {
    @Published var currentLanguage: Language {
        didSet {
            UserDefaults.standard.set(currentLanguage.rawValue, forKey: "AppLanguage")
            // 更新版本触发UI刷新
            self.version += 1
        }
    }
    
    @Published private(set) var version: Int = 0
    
    static let shared = LanguageManager()
    
    enum Language: String, CaseIterable {
        case english = "en"
        case chinese = "zh-Hans"
        
        var displayName: String {
            switch self {
            case .english: return "English"
            case .chinese: return "中文"
            }
        }
    }
    
    private init() {
        let savedLanguage = UserDefaults.standard.string(forKey: "AppLanguage") ?? Locale.current.languageCode
        currentLanguage = Language(rawValue: savedLanguage ?? "en") ?? .english
    }
    
    func localizedString(_ key: String) -> String {
        let path = Bundle.main.path(forResource: currentLanguage.rawValue, ofType: "lproj") ?? ""
        let bundle = Bundle(path: path) ?? Bundle.main
        return NSLocalizedString(key, bundle: bundle, comment: "")
    }
}

// 扩展String以支持本地化
extension String {
    var localized: String {
        return LanguageManager.shared.localizedString(self)
    }
}
