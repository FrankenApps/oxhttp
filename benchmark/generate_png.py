"""Renders the benchmark results as the bar charts result-small.png and result-large.png."""
import matplotlib.pyplot as plt

LIBRARIES = ['oxhttp', 'http\n(IOClient)', 'dio\n(HttpClient)']
COLORS = ['orange', 'darkblue', 'darkblue']

# Times in ms for oxhttp, http and dio, as printed by the benchmark app.
RESULTS = {
    'result-small.png': ('1 KB x 10000 Downloads\n(lower is better)', [4611, 7139, 8549]),
    'result-large.png': ('10 MB x 100 Downloads\n(lower is better)', [5222, 27329, 25565]),
}


def render(file_name, title, times):
    """Renders one horizontal bar chart of `times` to `file_name`."""
    max_value = max(times)

    plt.figure(figsize=(5, 3))
    bars = plt.barh(LIBRARIES, times, color=COLORS)
    plt.title(title)
    plt.xlabel('Response Time (ms)')
    # Leave room for the labels to the right of the bars.
    plt.xlim(0, max_value * 1.3)

    ax = plt.gca()
    ax.spines['top'].set_visible(False)
    ax.spines['right'].set_visible(False)

    for bar in bars:
        xval = bar.get_width()
        plt.text(xval + max_value * 0.05, bar.get_y() + bar.get_height() / 2, f'{xval} ms', va='center')

    plt.grid(False)
    plt.tight_layout()
    plt.savefig(file_name)
    plt.close()


for file_name, (title, times) in RESULTS.items():
    render(file_name, title, times)
