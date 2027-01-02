import Foundation
import QuartzCore
var info=mach_timebase_info_data_t()
mach_timebase_info(&info)
let t=CACurrentMediaTime()
for c in [CLOCK_MONOTONIC_RAW, CLOCK_MONOTONIC, CLOCK_UPTIME_RAW]{
print(c,(Double(clock_gettime_nsec_np(c))/1e9-t)*1e6)
}
print("continuous", (Double(mach_continuous_time())*Double(info.numer)/Double(info.denom)/1e9-t)*1e6)
