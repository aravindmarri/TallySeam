import ImageIO
import SwiftUI
import UIKit
import XCTest
@testable import TallySeam

/// Shared achievement cards: only for what was earned, only words from the catalog, and exactly the promised sizes.
@MainActor
final class AchievementShareTests: XCTestCase {
    private func progress(_ id: TallyAchievementID, earned: Bool) -> TallyAchievementProgress {
        let d = TallyAchievementService.definition(id)
        return TallyAchievementProgress(definition: d, count: earned ? d.target : 0, isEarned: earned, earnedAt: earned ? .now : nil, origin: earned ? .live : nil,
                                        availability: .available,
                                        evidence: [TallyAchievementEvidenceLine(label: "Private evidence", value: "Sample Store $1,234.56")], action: nil)
    }

    func testEveryEarnedAchievementCanBeSharedAndNoOther() {
        for id in TallyAchievementID.allCases {
            XCTAssertNotNil(AchievementShareContent(progress(id, earned: true)), id.rawValue)
            XCTAssertNil(AchievementShareContent(progress(id, earned: false)), id.rawValue)
        }
        XCTAssertNil(AchievementShareRequest([]))
    }

    func testStreakCardsStartAtAMilestone() {
        XCTAssertNil(AchievementShareContent(streakOf: 0))
        XCTAssertNil(AchievementShareContent(streakOf: 2))
        XCTAssertEqual(AchievementShareContent(streakOf: 3)?.title, "3 Days in a Row")
        XCTAssertEqual(AchievementShareContent(streakOf: 45)?.title, "30 Days in a Row")
        XCTAssertEqual(AchievementShareContent(streakOf: 9_999)?.title, "365 Days in a Row")
    }

    func testTheStreakIsLeftOutUntilItIsChosen() throws {
        let content = try XCTUnwrap(AchievementShareContent(progress(.momentum, earned: true)))
        XCTAssertNil(content.streakLine)
        XCTAssertEqual(content.withStreak(12).streakLine, "12-day streak")
        XCTAssertNil(content.withStreak(1).streakLine)
        XCTAssertNil(content.withStreak(nil).streakLine)
    }

    /// Everything on the card and in the caption comes from the catalog or this feature's own words.
    func testCardsHoldOnlyApprovedWords() throws {
        for id in TallyAchievementID.allCases {
            let content = try XCTUnwrap(AchievementShareContent(progress(id, earned: true)))
            let d = TallyAchievementService.definition(id)
            let approved = [AchievementShareContent.brand, AchievementShareContent.eyebrow, d.name, AchievementShareContent.message(id),
                            AchievementShareContent.tagline, AchievementShareContent.callToAction, AppLinks.downloadDisplay]
            XCTAssertEqual(content.lines, approved, id.rawValue)
            for text in content.lines + [content.caption, content.pictureDescription] {
                XCTAssertNil(text.range(of: #"[$€£¥₹]|\d+[.,]\d{2}"#, options: .regularExpression), text)
                for word in ["Sample Store", "evidence", "income", "expense", "balance", "net worth", "salary", "debt", "loan", "bank", "spent", "statement"] {
                    XCTAssertFalse(text.localizedCaseInsensitiveContains(word), "\(id.rawValue): \(text)")
                }
            }
        }
    }

    func testEveryAchievementHasALineOfItsOwn() {
        XCTAssertEqual(Set(TallyAchievementID.allCases.map(AchievementShareContent.message)).count, TallyAchievementID.allCases.count)
    }

    func testTheCaptionCarriesTheOneConfiguredAddress() throws {
        let content = try XCTUnwrap(AchievementShareContent(progress(.firstStitch, earned: true)))
        XCTAssertTrue(content.caption.hasSuffix(AppLinks.download))
        XCTAssertEqual(AppLinks.downloadDisplay, "aravindmarri.github.io/TallySeam")
        XCTAssertNotNil(URL(string: AppLinks.download)?.host())
    }

    func testPicturesAreExactlyTheFormatsPixels() throws {
        XCTAssertEqual(AchievementShareFormat.allCases.map { [$0.pixelWidth, $0.pixelHeight] }, [[1080, 1080], [1080, 1350], [1080, 1920]])
        // The longest words, with the streak: what is most likely not to fit.
        let content = try XCTUnwrap(AchievementShareContent(progress(.fullTally, earned: true))).withStreak(365)
        for format in AchievementShareFormat.allCases {
            let picture = try XCTUnwrap(AchievementSharePicture.draw(content, format: format), format.title)
            let decoded = try XCTUnwrap(UIImage(data: picture.png)?.cgImage)
            XCTAssertEqual(decoded.width, format.pixelWidth, format.title)
            XCTAssertEqual(decoded.height, format.pixelHeight, format.title)
            let attachment = XCTAttachment(image: picture.image)
            attachment.name = "share-card-\(format.rawValue)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    /// Nothing runs into the seam or off the card, whichever achievement it is, with the streak added.
    func testEveryCardFitsItsFormat() throws {
        let all = try TallyAchievementID.allCases.map { try XCTUnwrap(AchievementShareContent(progress($0, earned: true))) }
            + AchievementShareContent.streakMilestones.map { try XCTUnwrap(AchievementShareContent(streakOf: $0)) }
        for format in AchievementShareFormat.allCases {
            for content in all.flatMap({ [$0, $0.withStreak(365)] }) {
                let inside = UIHostingController(rootView: AchievementShareCard(content: content, format: format).inside.environment(\.dynamicTypeSize, .large))
                let height = inside.sizeThatFits(in: CGSize(width: format.width, height: 1)).height
                XCTAssertLessThanOrEqual(height, CGFloat(format.height), "\(content.title), \(format.title), streak \(content.streakDays ?? 0)")
            }
        }
    }

    /// The file has the picture and nothing about the person, the phone or the place.
    func testPicturesCarryNoMetadata() throws {
        let content = try XCTUnwrap(AchievementShareContent(progress(.dataGuardian, earned: true)))
        let picture = try XCTUnwrap(AchievementSharePicture.draw(content, format: .square))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(picture.png as CFData, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        XCTAssertNil(properties[kCGImagePropertyGPSDictionary])
        XCTAssertNil(properties[kCGImagePropertyTIFFDictionary].flatMap { ($0 as? [CFString: Any])?[kCGImagePropertyTIFFMake] })
        XCTAssertNil(properties[kCGImagePropertyPNGDictionary].flatMap { ($0 as? [CFString: Any])?[kCGImagePropertyPNGAuthor] })
    }
}
