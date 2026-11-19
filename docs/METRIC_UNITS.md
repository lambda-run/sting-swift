# Metric dimensions and reporting

`MetricQuantity` stores a finite canonical value and a `MetricDimension` exponent
vector. `MetricUnit` converts source units into that representation. For example,
`W` and `J/s` have the same dimensions and scale; `W*s`, `W·s`, and `Ws` represent
joules. A `25 %` source reading has canonical value `0.25` and unit `1`.

The axes are the seven SI dimensions plus information (bytes), tokens, and item
counts. Bytes, tokens and counts cannot be added or converted to each other.
Stable metric IDs still distinguish semantics within a dimension: process counts
and port counts share count units, but are different readings.

Arithmetic checks dimensions at runtime. Addition requires equal dimensions;
multiplication and division combine exponents. Dimension cancellation supports
dimensionless ratios, the foundation of Buckingham π analysis. This is not a
solver that discovers independent π groups from a set of variables.

Supported units include SI base units, J, W, Hz, seconds/minutes/hours, bytes/bits,
tokens, count, ratio and percent. Common SI prefixes apply to J/W/Hz/information;
binary prefixes apply to information. The compound grammar supports `*`, `·`,
`/`, and integer powers between -16 and 16. It deliberately does not guess unknown
units or handle affine temperature conversions. `B` is a byte and `b` is a bit.

Existing `Metrics` fields retain their Codable names and source scales. The
`reports` view adds explicit source values/units, canonical units, canonical
values, and dimension exponents. Missing or nonfinite measurements are omitted,
not converted to zero. Large integer counters retain their exact legacy wire
values; converting them to the report's Double can lose precision above 2^53.

`resource_read` exposes `metricReports.resource` and `metricReports.subtree` to
the assistant. Recognized computed-column units add a `measurement` report beside
their existing `value`. Reports do not infer measurements from names or scripts.

Computed columns convert compatible known source units to their requested unit,
including scaling descendant sums (`2 kJ + 500 Ws = 2500 J`). Incompatible units
are excluded from sums, matching the previous matching-unit filtering policy;
metric-backed columns reject recognized units of the wrong dimension. Opaque
custom units such as USD remain supported and aggregate only by exact label.
Legacy metric-backed columns with a blank display unit inherit the built-in
source's unit for conversion and reporting while retaining the stored blank
label. Blank-unit sums retain raw-label aggregation and omit a dimensional report
because the definition alone does not establish a source dimension.
