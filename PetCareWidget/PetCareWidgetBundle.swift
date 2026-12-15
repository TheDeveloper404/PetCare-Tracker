//
//  PetCareWidgetBundle.swift
//  PetCareWidget
//
//  Created by Liviu Băncilă on 15/12/2026.
//

import WidgetKit
import SwiftUI

@main
struct PetCareWidgetBundle: WidgetBundle {
    var body: some Widget {
        PetCareWidget()
        PetCareWidgetControl()
    }
}
