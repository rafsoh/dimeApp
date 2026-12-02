//
//  SettingsBackButton.swift
//  dime
//
//  Created by Rafael Soh on 5/11/23.
//

import Foundation
import SwiftUI

struct SettingsBackButton: View {
  var body: some View {
    Image(systemName: "chevron.backward")
      .font(.app(.subheadline, weight: .semibold))
      .foregroundColor(Color.SubtitleText)
      .padding(8)
      .background(Color.SecondaryBackground, in: Circle())
  }
}
