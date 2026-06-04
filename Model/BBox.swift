struct BBox {
    let x: Float
    let y: Float
    let width: Float
    let height: Float

    var x1: Float { x }
    var y1: Float { y }
    var x2: Float { x + width }
    var y2: Float { y + height }
    var area: Float { width * height }
    var centerX: Float { x + width / 2 }
    var centerY: Float { y + height / 2 }
}
