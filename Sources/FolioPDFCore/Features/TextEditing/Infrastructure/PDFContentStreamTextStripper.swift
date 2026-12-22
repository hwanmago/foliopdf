import CoreGraphics
import Foundation

/// Parses PDF content streams, tracks graphics state (`q`/`Q`/`cm`) and text state
/// (`BT`/`ET`/`Tm`/`Td`/`TD`/`T*`/`TL`), recursively traverses Form XObjects (`/Do`),
/// and strips text-showing operators (`Tj`/`TJ`/`'`/`"`) whose page-space anchor falls
/// inside any target region.
public final class PDFContentStreamTextStripper {
    private struct GraphicsState {
        var ctm: CGAffineTransform = .identity
        var fontSize: Double = 12
        var leading: Double = 0
        var rise: Double = 0
    }

    public struct StripReport {
        public let strippedOperatorCount: Int
        public let visitedStreamCount: Int
    }

    public init() {}

    /// Strips text-showing operators overlapping `regions` (in page space) from the
    /// first page of a normalized flat PDF document.
    public func stripText(inPDFData pdfData: Data, regions: [CGRect]) -> (data: Data, report: StripReport)? {
        guard !regions.isEmpty else {
            return (pdfData, StripReport(strippedOperatorCount: 0, visitedStreamCount: 0))
        }
        guard var doc = PDFContentStreamTokenizer.parseDocument(pdfData) else {
            return nil
        }

        let expandedRegions = regions.map { $0.insetBy(dx: -3, dy: -3) }
        guard let pageObj = doc.objects.values.first(where: { isPageObject($0) }) else {
            return nil
        }

        let resources = resolveResourcesDictionary(for: pageObj, in: doc)
        let contentRefs = resolveContentRefs(for: pageObj, in: doc)
        guard !contentRefs.isEmpty else {
            return (pdfData, StripReport(strippedOperatorCount: 0, visitedStreamCount: 0))
        }

        var strippedCount = 0
        var visitedCount = 0
        var activeXObjectStack = Set<Int>()
        var updatedResources = resources
        var resourcesDidChange = false

        for ref in contentRefs {
            guard var contentObj = doc.objects[ref],
                  let plain = PDFContentStreamTokenizer.decodeStreamData(of: contentObj) else {
                continue
            }
            visitedCount += 1
            let result = stripStreamBytes(
                [UInt8](plain),
                initialCTM: .identity,
                resourcesDict: updatedResources,
                document: &doc,
                regions: expandedRegions,
                activeXObjectStack: &activeXObjectStack
            )
            strippedCount += result.strippedCount
            visitedCount += result.nestedStreamsVisited
            if let modifiedRes = result.updatedResourcesDict {
                updatedResources = modifiedRes
                resourcesDidChange = true
            }
            PDFContentStreamTokenizer.encodeStreamData(Data(result.outputBytes), for: &contentObj)
            doc.objects[ref] = contentObj
        }

        if resourcesDidChange {
            applyUpdatedResources(updatedResources, toObjectNumber: pageObj.number, in: &doc)
        }

        let serialized = PDFContentStreamTokenizer.serializeDocument(doc)
        return (serialized, StripReport(strippedOperatorCount: strippedCount, visitedStreamCount: visitedCount))
    }

    private func applyUpdatedResources(_ newResources: String, toObjectNumber objNum: Int, in doc: inout PDFParsedDocument) {
        guard var ownerObj = doc.objects[objNum] else { return }
        if let resRef = PDFContentStreamTokenizer.extractFirstRef(afterKey: "/Resources", in: ownerObj.dictionaryText),
           var resObj = doc.objects[resRef], !resObj.hasStream {
            resObj.dictionaryText = newResources
            resObj.nonStreamBody = Data(newResources.utf8)
            doc.objects[resRef] = resObj
        } else if let inline = PDFContentStreamTokenizer.extractInlineDictionary(afterKey: "/Resources", in: ownerObj.dictionaryText) {
            ownerObj.dictionaryText = ownerObj.dictionaryText.replacingOccurrences(of: inline, with: newResources)
            if !ownerObj.hasStream {
                ownerObj.nonStreamBody = Data(ownerObj.dictionaryText.utf8)
            }
            doc.objects[objNum] = ownerObj
        }
    }

    private func isPageObject(_ obj: PDFIndirectObject) -> Bool {
        guard !obj.hasStream else { return false }
        let dict = obj.dictionaryText
        return dict.contains("/Type /Page") && !dict.contains("/Type /Pages")
            || dict.contains("/Type/Page") && !dict.contains("/Type/Pages")
    }

    private func resolveContentRefs(for pageObj: PDFIndirectObject, in doc: PDFParsedDocument) -> [Int] {
        let dict = pageObj.dictionaryText
        if let singleRef = PDFContentStreamTokenizer.extractFirstRef(afterKey: "/Contents", in: dict) {
            if let target = doc.objects[singleRef], !target.hasStream {
                return PDFContentStreamTokenizer.extractAllRefs(in: target.dictionaryText)
            }
            return [singleRef]
        }
        if let range = dict.range(of: "/Contents"),
           let open = dict[range.upperBound...].firstIndex(of: "["),
           let close = dict[open...].firstIndex(of: "]") {
            let inner = String(dict[dict.index(after: open)..<close])
            return PDFContentStreamTokenizer.extractAllRefs(in: inner)
        }
        return []
    }

    private func resolveResourcesDictionary(for obj: PDFIndirectObject, in doc: PDFParsedDocument) -> String {
        let dict = obj.dictionaryText
        if let ref = PDFContentStreamTokenizer.extractFirstRef(afterKey: "/Resources", in: dict),
           let target = doc.objects[ref] {
            return target.dictionaryText
        }
        if let inline = PDFContentStreamTokenizer.extractInlineDictionary(afterKey: "/Resources", in: dict) {
            return inline
        }
        return ""
    }

    private func resolveXObjectMap(from resourcesDict: String, in doc: PDFParsedDocument) -> [String: Int] {
        var xObjectDict = ""
        if let ref = PDFContentStreamTokenizer.extractFirstRef(afterKey: "/XObject", in: resourcesDict),
           let target = doc.objects[ref] {
            xObjectDict = target.dictionaryText
        } else if let inline = PDFContentStreamTokenizer.extractInlineDictionary(afterKey: "/XObject", in: resourcesDict) {
            xObjectDict = inline
        }
        guard !xObjectDict.isEmpty else { return [:] }

        guard let regex = try? NSRegularExpression(pattern: #"/([^\s/<>\[\]()]+)\s+(\d+)\s+\d+\s+R"#, options: []) else {
            return [:]
        }
        let range = NSRange(location: 0, length: xObjectDict.utf16.count)
        var map: [String: Int] = [:]
        for match in regex.matches(in: xObjectDict, options: [], range: range) {
            if let nameRange = Range(match.range(at: 1), in: xObjectDict),
               let refRange = Range(match.range(at: 2), in: xObjectDict),
               let refNum = Int(xObjectDict[refRange]) {
                map[String(xObjectDict[nameRange])] = refNum
            }
        }
        return map
    }

    private func stripStreamBytes(
        _ bytes: [UInt8],
        initialCTM: CGAffineTransform,
        resourcesDict: String,
        document doc: inout PDFParsedDocument,
        regions: [CGRect],
        activeXObjectStack: inout Set<Int>
    ) -> (outputBytes: [UInt8], strippedCount: Int, nestedStreamsVisited: Int, updatedResourcesDict: String?) {
        let tokens = PDFStreamLexer.tokenize(bytes)
        let xObjectMap = resolveXObjectMap(from: resourcesDict, in: doc)

        var stateStack: [GraphicsState] = []
        var state = GraphicsState(ctm: initialCTM)
        var textMatrix: CGAffineTransform = .identity
        var textLineMatrix: CGAffineTransform = .identity
        var pendingOperands: [PDFStreamToken] = []
        var output: [UInt8] = []
        var strippedCount = 0
        var nestedVisited = 0
        var currentResources = resourcesDict
        var resourcesChanged = false

        func emitOperation(operands: [PDFStreamToken], op: PDFStreamToken) {
            for operand in operands {
                output.append(contentsOf: operand.rawBytes)
                output.append(0x20)
            }
            output.append(contentsOf: op.rawBytes)
            output.append(0x0A)
        }

        for token in tokens {
            if !token.isOperator {
                pendingOperands.append(token)
                continue
            }

            let op = token.text
            let operands = pendingOperands
            pendingOperands.removeAll(keepingCapacity: true)

            switch op {
            case "q":
                stateStack.append(state)
                emitOperation(operands: operands, op: token)
            case "Q":
                if let restored = stateStack.popLast() {
                    state = restored
                }
                emitOperation(operands: operands, op: token)
            case "cm":
                if operands.count >= 6, let nums = lastSixDoubles(operands) {
                    let m = CGAffineTransform(a: nums[0], b: nums[1], c: nums[2], d: nums[3], tx: nums[4], ty: nums[5])
                    state.ctm = m.concatenating(state.ctm)
                }
                emitOperation(operands: operands, op: token)
            case "BT":
                textMatrix = .identity
                textLineMatrix = .identity
                emitOperation(operands: operands, op: token)
            case "ET":
                emitOperation(operands: operands, op: token)
            case "Tf":
                if operands.count >= 2, let size = Double(operands[operands.count - 1].text) {
                    state.fontSize = abs(size)
                }
                emitOperation(operands: operands, op: token)
            case "TL":
                if let leading = operands.last.flatMap({ Double($0.text) }) {
                    state.leading = leading
                }
                emitOperation(operands: operands, op: token)
            case "Ts":
                if let rise = operands.last.flatMap({ Double($0.text) }) {
                    state.rise = rise
                }
                emitOperation(operands: operands, op: token)
            case "Tm":
                if operands.count >= 6, let nums = lastSixDoubles(operands) {
                    let m = CGAffineTransform(a: nums[0], b: nums[1], c: nums[2], d: nums[3], tx: nums[4], ty: nums[5])
                    textMatrix = m
                    textLineMatrix = m
                }
                emitOperation(operands: operands, op: token)
            case "Td":
                if operands.count >= 2,
                   let tx = Double(operands[operands.count - 2].text),
                   let ty = Double(operands[operands.count - 1].text) {
                    let shift = CGAffineTransform(translationX: tx, y: ty)
                    textLineMatrix = shift.concatenating(textLineMatrix)
                    textMatrix = textLineMatrix
                }
                emitOperation(operands: operands, op: token)
            case "TD":
                if operands.count >= 2,
                   let tx = Double(operands[operands.count - 2].text),
                   let ty = Double(operands[operands.count - 1].text) {
                    state.leading = -ty
                    let shift = CGAffineTransform(translationX: tx, y: ty)
                    textLineMatrix = shift.concatenating(textLineMatrix)
                    textMatrix = textLineMatrix
                }
                emitOperation(operands: operands, op: token)
            case "T*":
                let shift = CGAffineTransform(translationX: 0, y: -state.leading)
                textLineMatrix = shift.concatenating(textLineMatrix)
                textMatrix = textLineMatrix
                emitOperation(operands: operands, op: token)
            case "Tj", "TJ", "'", "\"":
                if op == "'" {
                    let shift = CGAffineTransform(translationX: 0, y: -state.leading)
                    textLineMatrix = shift.concatenating(textLineMatrix)
                    textMatrix = textLineMatrix
                } else if op == "\"" {
                    let shift = CGAffineTransform(translationX: 0, y: -state.leading)
                    textLineMatrix = shift.concatenating(textLineMatrix)
                    textMatrix = textLineMatrix
                }

                let combined = textMatrix.concatenating(state.ctm)
                let operatorRect = estimateTextOperatorBounds(
                    operands: operands,
                    op: op,
                    combinedMatrix: combined,
                    fontSize: state.fontSize,
                    rise: state.rise
                )
                let hitsRegion = regions.contains { region in
                    region.intersects(operatorRect)
                }

                if hitsRegion {
                    strippedCount += 1
                    // Preserve line advance for `'` and `"` without showing glyphs.
                    if op == "'" || op == "\"" {
                        output.append(contentsOf: "T*\n".utf8)
                    }
                } else {
                    emitOperation(operands: operands, op: token)
                }
            case "Do":
                if let nameToken = operands.last,
                   nameToken.text.hasPrefix("/"),
                   let refNum = xObjectMap[String(nameToken.text.dropFirst())],
                   !activeXObjectStack.contains(refNum),
                   let formObj = doc.objects[refNum],
                   formObj.hasStream,
                   formObj.dictionaryText.contains("/Form"),
                   let formPlain = PDFContentStreamTokenizer.decodeStreamData(of: formObj) {
                    activeXObjectStack.insert(refNum)
                    nestedVisited += 1

                    let formMatrix: CGAffineTransform
                    if let mVals = PDFContentStreamTokenizer.extractNumberArray(afterKey: "/Matrix", in: formObj.dictionaryText),
                       mVals.count == 6 {
                        formMatrix = CGAffineTransform(a: mVals[0], b: mVals[1], c: mVals[2], d: mVals[3], tx: mVals[4], ty: mVals[5])
                    } else {
                        formMatrix = .identity
                    }
                    let nestedCTM = formMatrix.concatenating(state.ctm)
                    let nestedResources = resolveResourcesDictionary(for: formObj, in: doc)
                    let nestedResult = stripStreamBytes(
                        [UInt8](formPlain),
                        initialCTM: nestedCTM,
                        resourcesDict: nestedResources.isEmpty ? currentResources : nestedResources,
                        document: &doc,
                        regions: regions,
                        activeXObjectStack: &activeXObjectStack
                    )
                    activeXObjectStack.remove(refNum)
                    strippedCount += nestedResult.strippedCount
                    nestedVisited += nestedResult.nestedStreamsVisited

                    if nestedResult.strippedCount > 0 {
                        // Clone the stripped Form XObject into a fresh indirect object so
                        // other `/Do` invocations of the original XObject stay untouched.
                        let clonedObjNum = PDFContentStreamTokenizer.nextAvailableObjectNumber(in: doc)
                        let clonedName = "FolioClone\(clonedObjNum)"
                        var clonedObj = formObj
                        clonedObj = PDFIndirectObject(
                            number: clonedObjNum,
                            generation: 0,
                            dictionaryText: formObj.dictionaryText,
                            streamData: formObj.streamData,
                            hasStream: true,
                            nonStreamBody: Data()
                        )
                        PDFContentStreamTokenizer.encodeStreamData(Data(nestedResult.outputBytes), for: &clonedObj)
                        PDFContentStreamTokenizer.appendObject(clonedObj, to: &doc)
                        if let nestedUpdatedRes = nestedResult.updatedResourcesDict, !nestedResources.isEmpty {
                            applyUpdatedResources(nestedUpdatedRes, toObjectNumber: clonedObjNum, in: &doc)
                        }
                        if let xObjDictRef = PDFContentStreamTokenizer.extractFirstRef(afterKey: "/XObject", in: currentResources),
                           var xObjDictObj = doc.objects[xObjDictRef], !xObjDictObj.hasStream,
                           let closeRange = xObjDictObj.dictionaryText.range(of: ">>", options: .backwards) {
                            var updatedXObjDict = xObjDictObj.dictionaryText
                            updatedXObjDict.insert(contentsOf: " /\(clonedName) \(clonedObjNum) 0 R ", at: closeRange.lowerBound)
                            xObjDictObj.dictionaryText = updatedXObjDict
                            xObjDictObj.nonStreamBody = Data(updatedXObjDict.utf8)
                            doc.objects[xObjDictRef] = xObjDictObj
                        } else {
                            currentResources = PDFContentStreamTokenizer.addingXObjectEntry(
                                name: clonedName,
                                refNum: clonedObjNum,
                                inResourcesDict: currentResources
                            )
                            resourcesChanged = true
                        }
                        var rewrittenOperands = operands
                        rewrittenOperands[rewrittenOperands.count - 1] = PDFStreamToken(rawBytes: Array("/\(clonedName)".utf8), isOperator: false)
                        emitOperation(operands: rewrittenOperands, op: token)
                    } else {
                        emitOperation(operands: operands, op: token)
                    }
                } else {
                    emitOperation(operands: operands, op: token)
                }
            default:
                emitOperation(operands: operands, op: token)
            }
        }

        if !pendingOperands.isEmpty {
            for operand in pendingOperands {
                output.append(contentsOf: operand.rawBytes)
                output.append(0x20)
            }
        }

        return (output, strippedCount, nestedVisited, resourcesChanged ? currentResources : nil)
    }

    private func estimateTextOperatorBounds(
        operands: [PDFStreamToken],
        op: String,
        combinedMatrix: CGAffineTransform,
        fontSize: Double,
        rise: Double
    ) -> CGRect {
        let origin = CGPoint(x: 0, y: rise).applying(combinedMatrix)
        let glyphScaleX = hypot(combinedMatrix.a, combinedMatrix.b)
        let glyphScaleY = hypot(combinedMatrix.c, combinedMatrix.d)
        let height = max(fontSize * glyphScaleY, 4)

        let charCount: Double
        if let textOperand = operands.last {
            charCount = estimateCharacterCount(from: textOperand.rawBytes)
        } else {
            charCount = 1
        }
        // Conservative upper bound on horizontal text run width (ensures partial-line
        // right-side redactions always overlap and strip the operator safely).
        let estimatedAdvance = max(charCount * fontSize * 0.72, fontSize)
        let endPoint = CGPoint(x: estimatedAdvance, y: rise + height / max(glyphScaleY, 0.001)).applying(combinedMatrix)
        let minX = min(origin.x, endPoint.x)
        let maxX = max(origin.x, endPoint.x)
        let minY = min(origin.y, origin.y + height)
        let maxY = max(origin.y, origin.y + height)
        _ = glyphScaleX
        return CGRect(x: minX, y: minY, width: max(maxX - minX, 2), height: max(maxY - minY, 2))
    }

    private func estimateCharacterCount(from bytes: [UInt8]) -> Double {
        guard let first = bytes.first else { return 1 }
        if first == 0x28 { // Literal string (...)
            var count = 0
            var i = 1
            let end = max(1, bytes.count - 1)
            while i < end {
                if bytes[i] == 0x5C { i += 2 } else { i += 1 }
                count += 1
            }
            return max(1, Double(count))
        }
        if first == 0x3C { // Hex string <...> (typically 2-byte CID glyphs)
            let hexDigits = bytes.filter {
                ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x41 && $0 <= 0x46) || ($0 >= 0x61 && $0 <= 0x66)
            }.count
            return max(1, Double(hexDigits) / 2.5)
        }
        if first == 0x5B { // TJ array
            var total: Double = 0
            var i = 1
            while i < bytes.count {
                if bytes[i] == 0x28 {
                    let start = i
                    i += 1
                    var depth = 1
                    while i < bytes.count && depth > 0 {
                        if bytes[i] == 0x5C { i = min(i + 2, bytes.count); continue }
                        if bytes[i] == 0x28 { depth += 1 } else if bytes[i] == 0x29 { depth -= 1 }
                        i += 1
                    }
                    total += estimateCharacterCount(from: Array(bytes[start..<min(i, bytes.count)]))
                } else if bytes[i] == 0x3C {
                    let start = i
                    i += 1
                    while i < bytes.count && bytes[i] != 0x3E { i += 1 }
                    if i < bytes.count { i += 1 }
                    total += estimateCharacterCount(from: Array(bytes[start..<min(i, bytes.count)]))
                } else {
                    i += 1
                }
            }
            return max(1, total)
        }
        return 1
    }

    private func lastSixDoubles(_ tokens: [PDFStreamToken]) -> [Double]? {
        let slice = tokens.suffix(6)
        let values = slice.compactMap { Double($0.text) }
        return values.count == 6 ? values : nil
    }
}
