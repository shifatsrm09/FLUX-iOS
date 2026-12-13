import SwiftUI
import UIKit
import VLCKit

extension PlayerScreen {
    var telepartySidebar: some View {
        GeometryReader { geo in
            let isPortrait = geo.size.height > geo.size.width
            ZStack(alignment: .trailing) {
                Color.black.opacity(0.45)
                    .ignoresSafeArea()
                    .onTapGesture {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                            showTelepartySidebar = false
                        }
                        scheduleControlsAutoHide()
                    }

                TelepartyScreen(onClose: {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                        showTelepartySidebar = false
                    }
                    scheduleControlsAutoHide()
                })
                .padding(.top, isPortrait ? 8 : 0)
                    .frame(width: min(380, geo.size.width * (isPortrait ? 0.85 : 0.5)))
                    .frame(maxHeight: .infinity)

                    .background(Color(white: 0.08).ignoresSafeArea())
                    .transition(.move(edge: .trailing))
            }
        }
        .zIndex(20)
    }

    var aspectRatioPanel: some View {
        GeometryReader { geo in
            let isPortrait = geo.size.height > geo.size.width
            ZStack(alignment: isPortrait ? .bottom : .trailing) {
                Color.black.opacity(0.45)
                    .ignoresSafeArea()
                    .onTapGesture {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                            showAspectSheet = false
                        }
                        scheduleControlsAutoHide()
                    }

                VStack(spacing: 0) {
                    HStack {
                        Text("Aspect ratio")
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(.white)
                        Spacer()
                        Button {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                                showAspectSheet = false
                            }
                            scheduleControlsAutoHide()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.85))
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)


                    Divider().background(Color.white.opacity(0.12))

                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(VLCAspectOption.allCases) { option in
                                let isSelected = aspectOption == option
                                Button {
                                    chooseAspect(option)
                                    showCenterHUD(option.rawValue)
                                    withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                                        showAspectSheet = false
                                    }
                                    scheduleControlsAutoHide()
                                } label: {
                                    HStack {
                                        Text(option.rawValue)
                                            .font(.subheadline)
                                            .foregroundStyle(.white.opacity(isSelected ? 1 : 0.75))
                                        Spacer()
                                        if isSelected {
                                            Image(systemName: "checkmark")
                                                .font(.subheadline.weight(.medium))
                                                .foregroundStyle(.white.opacity(0.7))
                                        }
                                    }
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                                    .frame(minHeight: 44)
                                    .background(isSelected ? Color.white.opacity(0.07) : Color.clear)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                    .padding(.bottom, geo.safeAreaInsets.bottom)
                }
                .frame(
                    width: isPortrait ? geo.size.width : min(380, geo.size.width * 0.5),
                    height: isPortrait ? geo.size.height * 0.5 : geo.size.height
                )

                .background(Color(white: 0.08).ignoresSafeArea())
                .transition(.move(edge: isPortrait ? .bottom : .trailing))
            }
        }
        .ignoresSafeArea()
        .zIndex(20)
    }
}
