"""Renders a benchmark result as a horizontal bar chart to generated.png."""
import matplotlib.pyplot as plt

libraries = ['oxhttp', 'http\n(IOClient)', 'dio\n(HttpClient)']
colors = ['orange', 'darkblue', 'darkblue']

title = '10 MB x 100 Downloads\n(lower is better)'
times = [2394, 12527, 13091]

# The small-file result; use it instead of the values above to render that chart.
#title = '1 KB x 10000 Downloads\n(lower is better)'
#times = [1010, 2174, 2758]

max_value = max(times)

plt.figure(figsize=(5, 3))
bars = plt.barh(libraries, times, color=colors)
plt.title(title)
plt.xlabel('Response Time (ms)')
# Leave room for the labels to the right of the bars.
plt.xlim(0, max(times) + max_value * 0.3)

ax = plt.gca()
ax.spines['top'].set_visible(False)
ax.spines['right'].set_visible(False)

for bar in bars:
    xval = bar.get_width()
    plt.text(xval + max_value * 0.05, bar.get_y() + bar.get_height()/2, f'{xval} ms', va='center')

plt.grid(False)

plt.tight_layout()
plt.savefig('generated.png')
