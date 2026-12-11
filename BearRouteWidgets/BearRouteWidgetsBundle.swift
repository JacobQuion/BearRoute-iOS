//
//  BearRouteWidgetsBundle.swift
//  BearRouteWidgets
//
//  Created by Jacob Quion on 12/9/26.
//

import WidgetKit
import SwiftUI

@main
struct BearRouteWidgetsBundle: WidgetBundle {
    var body: some Widget {
        DiningWidget()
        LibraryWidget()
        GymWidget()
        CampanileWidget()
    }
}
