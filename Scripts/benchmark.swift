// Triggers the switcher's built-in benchmark (see Sources/Paneshift/Benchmark.swift).
import Foundation
DistributedNotificationCenter.default().postNotificationName(
    .init("com.paneshift.Paneshift.benchmark"), object: nil, userInfo: nil, deliverImmediately: true)
print("Benchmark started; results are in: /usr/bin/log show --last 2m --predicate 'process == \"Paneshift\"'")
