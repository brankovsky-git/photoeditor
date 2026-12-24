#if targetEnvironment(simulator)
import CoreML

enum MLComputeDeviceLookup {
    static var cpu: MLComputeDevice? {
        MLComputeDevice.allComputeDevices.first { if case .cpu = $0 { return true } else { return false } }
    }
}
#endif
