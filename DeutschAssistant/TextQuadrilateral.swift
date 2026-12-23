import CoreGraphics

// Points are in image pixels with the origin at the upper-left.
nonisolated struct TextQuadrilateral: Sendable {
    let topLeft: CGPoint
    let topRight: CGPoint
    let bottomRight: CGPoint
    let bottomLeft: CGPoint

    var corners: [CGPoint] { [topLeft, topRight, bottomRight, bottomLeft] }
    var leading: CGPoint { topLeft.interpolated(to: bottomLeft, fraction: 0.5) }
    var trailing: CGPoint { topRight.interpolated(to: bottomRight, fraction: 0.5) }
    var center: CGPoint { leading.interpolated(to: trailing, fraction: 0.5) }
    var width: CGFloat { leading.distance(to: trailing) }
    var height: CGFloat { (topLeft.distance(to: bottomLeft) + topRight.distance(to: bottomRight)) / 2 }

    var outline: CGPath {
        let path = CGMutablePath()
        path.addLines(between: corners)
        path.closeSubpath()
        return path
    }

    func contains(_ point: CGPoint) -> Bool {
        let points = corners
        let sides = points.indices.map { index in
            let first = points[index]
            return points[(index + 1) % points.count].offset(from: first).cross(point.offset(from: first))
        }
        return sides.allSatisfy { $0 >= 0 } || sides.allSatisfy { $0 <= 0 }
    }

    var direction: CGVector {
        let length = max(width, 1)
        return CGVector(dx: (trailing.x - leading.x) / length, dy: (trailing.y - leading.y) / length)
    }

    var normal: CGVector {
        let direction = direction
        return CGVector(dx: -direction.dy, dy: direction.dx)
    }

    func squaredDistanceToCenterline(from point: CGPoint) -> CGFloat {
        let offset = point.offset(from: leading)
        let length = width
        let direction = direction
        let advance = min(max(offset.dot(direction), 0), length)
        let dx = offset.dx - advance * direction.dx
        let dy = offset.dy - advance * direction.dy
        return dx * dx + dy * dy
    }
}

extension CGPoint {
    nonisolated func interpolated(to other: CGPoint, fraction: CGFloat) -> CGPoint {
        CGPoint(x: x + (other.x - x) * fraction, y: y + (other.y - y) * fraction)
    }

    fileprivate nonisolated func distance(to other: CGPoint) -> CGFloat {
        hypot(x - other.x, y - other.y)
    }
}

extension CGPoint {
    nonisolated func offset(from origin: CGPoint) -> CGVector {
        CGVector(dx: x - origin.x, dy: y - origin.y)
    }

    nonisolated func projection(onto direction: CGVector) -> CGFloat {
        x * direction.dx + y * direction.dy
    }
}

extension CGVector {
    nonisolated func dot(_ other: CGVector) -> CGFloat {
        dx * other.dx + dy * other.dy
    }

    fileprivate nonisolated func cross(_ other: CGVector) -> CGFloat {
        dx * other.dy - dy * other.dx
    }
}
