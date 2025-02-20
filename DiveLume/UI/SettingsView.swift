//
//  SettingsView.swift
//  DiveLume
//
//  Created by GuangBao Xu on 2025/2/20.
//

import SwiftUI

struct SettingsView: View {
    @ObservedObject private var languageManager = LanguageManager.shared
    @Environment(\.presentationMode) var presentationMode
    // @AppStorage("autoSave") private var autoSave = false
    
    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("language".localized)) {
                    Picker("language".localized, selection: $languageManager.currentLanguage) {
                        ForEach(LanguageManager.Language.allCases, id: \.self) { language in
                            Text(language.displayName)
                                .tag(language)
                        }
                    }
                }
                
                // Section(header: Text("auto_save".localized)) {
                //     Toggle("auto_save".localized, isOn: $autoSave)
                // }
            }
            .navigationTitle("settings".localized)
            .navigationBarItems(trailing: Button("ok".localized) {
                presentationMode.wrappedValue.dismiss()
            })
        }
    }
} 
