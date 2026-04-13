import ClipboardCore
import Foundation

let host = CopyServiceHost()
let listener = NSXPCListener.service()
listener.delegate = host
listener.resume()

RunLoop.main.run()
