import VIPS

try VIPS.start()
let image = try VIPSImage.black(width: 4, height: 2)
guard image.size.width == 4 else { fatalError("wrong image size") }
