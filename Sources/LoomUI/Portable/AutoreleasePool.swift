#if !canImport(ObjectiveC)
package func autoreleasepool<Result>(invoking body: () throws -> Result) rethrows -> Result { try body() }
#endif
