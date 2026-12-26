# Oil, fuel and oil analysis

## Oil & Fuel

Oil and fuel added when logging a flight are recorded automatically. The **Oil & Fuel** tab also takes records on their own (**+ Add Oil** / **+ Add Fuel**): quantity added, level after, product and tach time.

It charts consumption and shows averages over the last 20 intervals, ignoring outliers. The records list shows the latest 50; older ones load as you scroll down (or with **Load more**). Tick **Exclude from averages** for an oil change, so the oil added isn't counted as consumption.

## Fuel records and the engine monitor

With engine recordings (see [Flights](flights.md#engine-recordings)), **Oil & Fuel → Fuel vs. monitor** compares the fuel you logged with what the monitor's fuel flow says was burned, from fill to fill.

- **How far off the monitor is**: for example "reads 3% high", with how much the fills vary by themselves. When the monitor's error clearly changed at some point, the dates before and after are shown apart, and only the latest count.
- **Fuel records to check**: the monitor's tank gauges show fuel going in that wasn't logged, or an amount that can't be right. **Add this fill** or **Edit record** fixes it; **The record is right** or **No fuel was added** puts it aside. Until then the fills next to it aren't counted. This needs a monitor that records its tank gauges.
- **Fill by fill** lists each one.

It needs every flight in between recorded: fills with flying that has no recording are skipped.

### K-factor calculator

The K-factor is how many pulses per gallon the monitor expects from its fuel flow sensor. Enter the one set in the monitor now, and the calculator works out a better one from your fills:

> new K-factor = monitor's gallons × current K-factor ÷ gallons at the pump

That's the formula in Electronics International's CGR-30P manual, where the K-factor is set on the Fuel K-Factor screen with the engine off. Several fills to the same level give a better answer than one. After changing it in the monitor, save the new K-factor and the date under **After changing it in the monitor**: the comparison starts over from then.

Keep planning fuel by what you see in the tanks, not by the monitor alone.

## Oil analysis

**Oil & Fuel → Oil analysis** tracks lab results and charts wear metals over time.

- **Import report**: upload an AvLab or Blackstone PDF. Every sample on it, including earlier ones, is added unless it's already there.
- **+ Add Oil Analysis**: enter results by hand.

Look for a steady trend rather than a single reading. Lead is left off the chart: it comes from 100LL and reads in the thousands.
