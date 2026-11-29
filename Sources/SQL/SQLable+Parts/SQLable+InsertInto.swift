//
//  SQLable+InsertInto.swift
//  SQLCore
//
//  Created by Mihael Isaev on 13/11/2018.
//

import Foundation

extension SQLable {
    public subscript (newColumns items: NewColumn...) -> SQLable {
        newColumns(items)
    }
    
    public subscript (newColumns items: [NewColumn]) -> SQLable {
        newColumns(items)
    }
    
    public func newColumns(_ items: NewColumn...) -> SQLable {
        newColumns(items)
    }
    
    public func newColumns(_ items: [NewColumn]) -> SQLable {
        var parts: [SQLPart] = self.parts
        parts.appendSpaceIfNeeded()
        parts.append(o: .openBracket)
        items.enumerated().forEach { i, v in
            if i > 0 {
                parts.append(o: .comma)
                parts.append(o: .space)
            }
            parts.append(contentsOf: v.parts)
        }
        parts.append(o: .closeBracket)
        return _SQLStructuralComposition.reconstructingSequentialContinuation(from: self, resultParts: parts)
    }
    
    public subscript (fields items: SQLable...) -> SQLable {
        fields(items)
    }
    
    public subscript (fields items: [SQLable]) -> SQLable {
        fields(items)
    }
    
    /// Represent just a list of fields in round brackets separated by comma
    public func fields(_ items: SQLable...) -> SQLable {
        fields(items)
    }
    
    /// Represent just a list of fields in round brackets separated by comma
    public func fields(_ items: [SQLable]) -> SQLable {
        var parts: [SQLPart] = self.parts
        parts.appendSpaceIfNeeded()
        parts.append(o: .openBracket)
        items.compactMap { v -> SQLPart? in
            if let part = v.parts.first as? SQLKeyPathable, let lastPath = part.paths.last {
                return SQLPartColumn(lastPath)
            } else if let name = v as? String {
                return SQLPartColumn(name)
            }
            return nil
        }
        .enumerated()
        .forEach { i, v in
            if i > 0 {
                parts.append(o: .comma)
                parts.append(o: .space)
            }
            parts.append(v)
        }
        parts.append(o: .closeBracket)
        return _SQLStructuralComposition.reconstructingSequentialContinuation(from: self, resultParts: parts)
    }
    
    public var insert: SQLable {
        var parts: [SQLPart] = self.parts
        parts.appendSpaceIfNeeded()
        parts.append(o: .insert)
        return _SQLStructuralComposition.reconstructingSequentialContinuation(from: self, resultParts: parts)
    }
    
    public var into: SQLable {
        var parts: [SQLPart] = self.parts
        parts.appendSpaceIfNeeded()
        parts.append(o: .into)
        return _SQLStructuralComposition.reconstructingSequentialContinuation(from: self, resultParts: parts)
    }
    
    public subscript (table item: SQLable) -> SQLable {
        var parts: [SQLPart] = self.parts
        parts.appendSpaceIfNeeded()
        if let name = item as? String {
            parts.append(SQLPartTable(name))
        } else {
            parts.append(contentsOf: item.parts)
        }
        return _SQLStructuralComposition.reconstructingSequentialContinuation(from: self, resultParts: parts)
    }
    
    public func insertInto(_ table: SQLable, fields: SQLable...) -> SQLable {
        insertInto(table, fields: fields)
    }
    public func insertInto(_ table: SQLable, fields: [SQLable]) -> SQLable {
        let baseParts = parts
        let targetParts: [SQLPart]
        if let name = table as? String {
            targetParts = [SQLPartTable(name)]
        } else {
            targetParts = table.parts
        }
        let insertBaseParts = _SQLStructuralComposition.semanticallyAppending(
            [
                SQLPartOperator.space,
                SQLPartOperator.insert,
                SQLPartOperator.space,
                SQLPartOperator.into,
                SQLPartOperator.space
            ] + targetParts,
            to: baseParts,
            provenance: nil
        ).parts

        var emittedColumns: [SQLPart] = []
        var semanticColumns: [SQLPreparationColumnReference] = []
        var fieldsAreKnown = !fields.isEmpty
        for field in fields {
            let fieldParts = field.parts
            let emitted: SQLPart?
            if let keyPath = fieldParts.first as? SQLKeyPathable,
               let lastPath = keyPath.paths.last {
                emitted = SQLPartColumn(lastPath)
            } else if let name = field as? String {
                emitted = SQLPartColumn(name)
            } else {
                emitted = nil
                fieldsAreKnown = false
            }
            guard let emitted else { continue }
            if !emittedColumns.isEmpty {
                emittedColumns.append(SQLPartOperator.comma)
                emittedColumns.append(SQLPartOperator.space)
            }
            emittedColumns.append(emitted)
            if let column = emitted as? SQLPartColumn, !column.name.isEmpty {
                semanticColumns.append(SQLPreparationColumnReference(
                    catalog: nil,
                    schema: nil,
                    table: nil,
                    column: column.name
                ))
            } else {
                fieldsAreKnown = false
            }
        }

        let relation = _SQLPreparationStructure.directRelation(in: targetParts)
        let columns = fieldsAreKnown && semanticColumns.count == fields.count
            ? semanticColumns
            : nil
        let provenance = _SQLPreparationStatementComposition.insertCandidateProvenance(
            from: baseParts,
            relation: relation,
            columns: columns
        )

        var tail: [SQLPart] = [
            SQLPartOperator.space,
            SQLPartOperator.openBracket
        ]
        tail += emittedColumns
        tail.append(SQLPartOperator.closeBracket)
        return _SQLStructuralComposition.semanticallyAppending(
            tail,
            to: insertBaseParts,
            provenance: provenance
        )
    }

    /// Appends `INSERT INTO` and a target table without synthesizing an empty
    /// field list.
    public func insertInto(_ table: SQLable) -> SQLable {
        insert.into[table: table]
    }

}
