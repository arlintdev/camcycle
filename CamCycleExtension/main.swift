import CoreMediaIO
import Foundation

let providerSource = CamCycleProviderSource(clientQueue: nil)
CMIOExtensionProvider.startService(provider: providerSource.provider)
CFRunLoopRun()
