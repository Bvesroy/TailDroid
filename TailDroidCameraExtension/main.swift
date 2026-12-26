import Foundation
import CoreMediaIO

let providerSource = TailDroidProviderSource(clientQueue: nil)
CMIOExtensionProvider.startService(provider: providerSource.provider)
CFRunLoopRun()
