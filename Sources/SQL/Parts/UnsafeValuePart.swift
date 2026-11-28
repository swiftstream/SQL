//
//  UnsafeValuePart.swift
//  SwifQL
//
//  Created by Mihael Isaev on 27.01.2020.
//

import Foundation

public struct SQLPartUnsafeValue: SQLPart {
    var unsafeValue: Encodable
    var preparationOccurrenceId: SQLPreparationOccurrenceId?
    
    public init (_ value: Encodable) {
        unsafeValue = value
        preparationOccurrenceId = nil
    }

    func rekeyedForPreparationSemanticEmbedding(
        to occurrenceId: SQLPreparationOccurrenceId
    ) -> Self {
        var copy = self
        copy.preparationOccurrenceId = occurrenceId
        return copy
    }

    func trackedForPreparationSemantics() -> (
        part: Self,
        occurrenceId: SQLPreparationOccurrenceId
    ) {
        let occurrenceId = SQLPreparationOccurrenceId()
        return (
            rekeyedForPreparationSemanticEmbedding(to: occurrenceId),
            occurrenceId
        )
    }
}
