"""Log selected IOPowerSource counters on the paired test device. No pairing or writes."""
import asyncio
import csv
import os
import sys
import time
from pymobiledevice3.lockdown import create_using_usbmux
from pymobiledevice3.services.diagnostics import DiagnosticsService

async def main():
    columns = ["SystemLoadAccumulatorCount", "AccumulatedSystemEnergyConsumed",
               "AccumulatedSystemLoad", "SystemLoad", "SystemPowerIn", "BatteryPower",
               "SystemVoltageIn", "SystemCurrentIn", "PowerTelemetryErrorCount"]
    out = csv.writer(sys.stdout)
    out.writerow(["hostTime", "deviceTime", "external", "charging"] + columns)
    async with await create_using_usbmux(serial=os.environ["TARGET"],autopair=False) as dev:
        if not dev.paired and not await dev.validate_pairing():
            raise RuntimeError("An existing paired development device is required")
        async with DiagnosticsService(dev) as diag:
            previous = -1
            while True:
                data = await diag.get_battery()
                v = data["PowerTelemetryData"]
                if v[columns[0]] != previous:
                    out.writerow([time.time(), data["UpdateTime"], int(data["ExternalConnected"]),
                                  int(data["IsCharging"])] + [v[k] for k in columns])
                    sys.stdout.flush()
                    previous = v[columns[0]]
                await asyncio.sleep(1)

if __name__ == "__main__":
    asyncio.run(main())
