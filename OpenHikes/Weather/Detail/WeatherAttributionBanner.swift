//
//  WeatherAttributionBanner.swift
//  OpenHikes
//
//  Apple Weather's credits on the weather sheet: the mark and the legal link
//  at its head, and the fuller wording at its foot.
//
//  App Review rejected a build under guideline 5.2.5 because it could not find
//  the mark at the foot. So the mark leads the sheet, above the temperature:
//  under that, the largest text size pushed it off a half sheet.
//  `testTheWeatherSheetOpensOnAppleWeathersCredits` holds it on screen, at
//  that size and at both heights.
//

import SwiftUI

struct WeatherAttributionBanner: View {
    private static let spacing: CGFloat = 14

    /// `nil` until WeatherKit answers, and for good if it never does.
    let marks: WeatherAttributionMarks?

    var body: some View {
        HStack(spacing: Self.spacing) {
            WeatherAttributionMark(marks: marks, showsTextUntilLoaded: true)
                // The audit sizes this element too, and the frame alone is not
                // enough: the element keeps the image's bounds until the shape
                // says otherwise.
                .frame(minHeight: AccessibilityMetrics.minimumTapTarget)
                .contentShape(.accessibility, .rect)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(AppleWeatherAttribution.serviceName)
                .accessibilityIdentifier("weather-mark")
            Link(destination: marks?.legalPageURL ?? AppleWeatherAttribution.fallbackLegalPageURL) {
                // On the text and not on the link, where iOS 18 draws no
                // underline. White like everything on the sheet, the link has
                // nothing else to say it can be tapped.
                Text(String(localized: "Legal", comment: "Link to Apple Weather's legal attribution page"))
                    .underline()
            }
                .font(.footnote.weight(.medium))
                // On the link and not as padding in its label, so that "Legal"
                // stays level with the mark.
                .minimumTapTarget()
                // Not Apple's `legalAttributionText`, which is paragraphs of
                // sources and stands at the foot of the sheet.
                .accessibilityIdentifier("weather-legal-link-top")
        }
        .frame(maxWidth: .infinity)
    }
}

/// Apple Weather's credits in full, which WeatherKit's terms ask for on the
/// screen showing its data.
///
/// Every branch shows the words "Apple Weather" and offers the legal link,
/// because the mark comes over the network and may never arrive.
struct WeatherDataSource: View {
    private static let spacing: CGFloat = 6
    private static let topPadding: CGFloat = 12

    let marks: WeatherAttributionMarks?

    var body: some View {
        VStack(spacing: Self.spacing) {
            // Nothing while it loads, and nothing aloud: the line below
            // already says "Apple Weather".
            WeatherAttributionMark(marks: marks, showsTextUntilLoaded: false)
                .accessibilityHidden(true)

            Text("Weather data provided by \(AppleWeatherAttribution.serviceName)")
                .font(.footnote)
                .accessibilityIdentifier("weather-attribution")

            // Apple's own list of sources where it has come, as the small
            // print it is, and a title of ours until then.
            Link(destination: marks?.legalPageURL ?? AppleWeatherAttribution.fallbackLegalPageURL) {
                if let marks {
                    Text(marks.linkTitle)
                        .font(.caption2)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, Self.spacing)
                } else {
                    Text(WeatherAttributionMarks.defaultLinkTitle)
                        .font(.footnote.weight(.medium))
                        .underline()
                }
            }
            .minimumTapTarget()
            .accessibilityIdentifier("weather-legal-link")
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.top, Self.topPadding)
        .padding(.horizontal, WeatherCardMetrics.padding)
    }
}

/// The combined " Weather" mark Apple publishes.
private struct WeatherAttributionMark: View {
    let marks: WeatherAttributionMarks?
    /// Whether the same words stand in as text until the mark arrives, which
    /// they must where the mark is alone on its line.
    let showsTextUntilLoaded: Bool

    var body: some View {
        if let marks {
            AsyncImage(url: marks.markURL) { phase in
                if let image = phase.image {
                    image
                        .resizable()
                        .scaledToFit()
                        .frame(height: AppleWeatherAttribution.markHeight)
                } else {
                    textMark
                }
            }
            // As wide as the mark and no wider, or the image takes the row and
            // cannot be centered.
            .fixedSize()
        } else {
            textMark
        }
    }

    @ViewBuilder private var textMark: some View {
        if showsTextUntilLoaded {
            Text(verbatim: AppleWeatherAttribution.textMark)
                .font(.subheadline.weight(.semibold))
        }
    }
}
