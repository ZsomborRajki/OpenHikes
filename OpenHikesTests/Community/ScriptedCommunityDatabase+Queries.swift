//
//  ScriptedCommunityDatabase+Queries.swift
//  OpenHikesTests
//
//  What each query the schema has an index for finds.
//

import CloudKit
import CoreLocation
import Foundation
@testable import OpenHikes

nonisolated extension ScriptedCommunityDatabase {
    /// `nil` for a query the public database would refuse.
    static func matcher(for query: CKQuery) -> ((CKRecord) -> Bool)? {
        let recordType = query.recordType
        let comparison = query.predicate as? NSComparisonPredicate
        let matches: ((CKRecord) -> Bool)? = switch recordType {
        case CommunitySchema.noticeType:
            query.predicate.predicateFormat == "TRUEPREDICATE" ? { _ in true } : nil
        case CommunitySchema.listingType:
            comparison.flatMap { comparison in
                references(by: comparison, field: CommunitySchema.Listing.submission)
                    ?? distance(by: comparison)
                    ?? title(by: comparison)
            }
        case CommunitySchema.contributionType:
            comparison.flatMap { comparison in
                references(by: comparison, field: CommunitySchema.Contribution.photoSubmission)
                    ?? target(by: comparison)
            }
        default:
            nil
        }
        return matches.map { matches in { $0.recordType == recordType && matches($0) } }
    }

    /// Whether `expression` is `field` by itself. Its type is asked first,
    /// because reading `keyPath` off any other kind raises.
    private static func isField(_ field: String, _ expression: NSExpression) -> Bool {
        expression.expressionType == .keyPath && expression.keyPath == field
    }

    /// A published record by the submission it names: one of several, as the
    /// queue asks, or one alone, as an author's device does.
    private static func references(
        by comparison: NSComparisonPredicate,
        field: String
    ) -> ((CKRecord) -> Bool)? {
        guard isField(field, comparison.leftExpression) else { return nil }
        let asked = comparison.rightExpression.constantValue
        let wanted: Set<CKRecord.ID>
        if comparison.predicateOperatorType == .in, let references = asked as? [CKRecord.Reference] {
            wanted = Set(references.map(\.recordID))
        } else if comparison.predicateOperatorType == .equalTo, let reference = asked as? CKRecord.Reference {
            wanted = [reference.recordID]
        } else {
            return nil
        }
        return { record in
            (record[field] as? CKRecord.Reference).map { wanted.contains($0.recordID) } ?? false
        }
    }

    /// The contributions published onto one hike.
    private static func target(by comparison: NSComparisonPredicate) -> ((CKRecord) -> Bool)? {
        let field = CommunitySchema.Contribution.listing
        guard isField(field, comparison.leftExpression),
              comparison.predicateOperatorType == .equalTo,
              let listingID = comparison.rightExpression.constantValue as? String
        else { return nil }
        return { $0[field] as? String == listingID }
    }

    /// The listings that start within a distance of a place.
    private static func distance(by comparison: NSComparisonPredicate) -> ((CKRecord) -> Bool)? {
        let field = CommunitySchema.Listing.location
        let asked = comparison.leftExpression
        guard asked.expressionType == .function,
              asked.function == "distanceToLocation:fromLocation:",
              let arguments = asked.arguments, arguments.count == 2,
              isField(field, arguments[0]),
              let origin = arguments[1].constantValue as? CLLocation,
              comparison.predicateOperatorType == .lessThan,
              let meters = comparison.rightExpression.constantValue as? Double
        else { return nil }
        return { record in
            (record[field] as? CLLocation).map { $0.distance(from: origin) < meters } ?? false
        }
    }

    /// The listings with every asked word in their title, the one field of
    /// theirs with a full-text index.
    private static func title(by comparison: NSComparisonPredicate) -> ((CKRecord) -> Bool)? {
        guard comparison.leftExpression.expressionType == .evaluatedObject,
              comparison.predicateOperatorType == .contains,
              let asked = comparison.rightExpression.constantValue as? String
        else { return nil }
        let words = asked.lowercased().split(separator: " ")
        return { record in
            let title = (record[CommunitySchema.Listing.title] as? String ?? "").lowercased().split(separator: " ")
            return words.allSatisfy(title.contains)
        }
    }
}
