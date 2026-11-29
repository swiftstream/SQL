//
//  QueryParts.swift
//  SwifQL
//
//  Created by Mihael Isaev on 18.05.2020.
//

import Foundation

public class QueryParts {
    public var joins: [SQLJoinBuilder] = []
    public var wheres: [SQLable] = []
    public var groupBy: [SQLable] = []
    public var havings: [SQLable] = []
    public var orderBy: [OrderByItem] = []
    public var offset: Int?
    public var limit: Int?
    
    public init () {}
    
    public func copy() -> QueryParts {
        let copy = QueryParts()
        
        copy.joins = joins
        copy.wheres = wheres
        copy.groupBy = groupBy
        copy.havings = havings
        copy.orderBy = orderBy
        copy.offset = offset
        copy.limit = limit
        
        return copy
    }
    
    public func buildQuery() -> SQLable {
        appending(to: SQL)
    }

    public func appended(to query: SQLable) -> SQLable {
        appending(to: query)
    }

    private func appending(to base: SQLable) -> SQLable {
        var query = base
        joins.forEach {
            query = _SQLStructuralComposition.appendingStatementJoin($0, to: query)
        }
        query = appendingWheres(to: query)
        if groupBy.count > 0 {
            query = query.groupBy(groupBy)
        }
        havings.enumerated().forEach {
            if $0.offset == 0 {
                query = query.having($0.element)
            } else {
                query = query && $0.element
            }
        }
        if orderBy.count > 0 {
            query = query.orderBy(orderBy)
        }
        if let limit = limit {
            query = query.limit(limit)
        }
        if let offset = offset {
            query = query.offset(offset)
        }
        return query
    }

    private func appendingWheres(to base: SQLable) -> SQLable {
        var query = base
        for (index, predicate) in wheres.enumerated() {
            if index == 0 {
                query = query.where(predicate)
            } else {
                query = _SQLStructuralComposition.appendingWhereConjunction(
                    predicate,
                    to: query
                )
            }
        }
        return query
    }
}
