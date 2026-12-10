/*
 * mb81_eq.c — LADSPA mono EQ for the MacBook8,1 built-in speakers.
 *
 * Same filter chain as the PipeWire filter-chain in
 * thomas-shirley/macbook8.1-speaker-driver (51-macbook81-speaker.conf),
 * implemented as RBJ cookbook biquads. PulseAudio's module-ladspa-sink
 * instantiates one copy per channel.
 *
 * Ports: 0 = In, 1 = Out, 2 = Preamp (dB, default 10 = upstream "preL/R").
 *
 * build: gcc -O2 -fPIC -shared -o mb81_eq.so mb81_eq.c -lm
 */
#include <ladspa.h>
#include <math.h>
#include <stdlib.h>

enum { HS, HP, PK };
struct band { int type; double f, q, g; };

/* order matters: identical to the upstream links[] chain */
static const struct band bands[] = {
	{ HP, 134.0,   0.707,   0.0 },
	{ HP, 137.0,   0.707,   0.0 },
	{ PK, 258.0,   0.79,    4.0 },
	{ PK, 365.0,   5.05,   -2.0 },
	{ PK, 1800.0,  2.32,   -3.5 },
	{ HS, 265.0,   1.65,   -3.0 },
	{ PK, 875.0,   0.62,  -10.0 },
	{ PK, 12800.0, 0.56,  -14.0 },
	{ PK, 3000.0,  0.96,   -5.0 },
	{ PK, 4870.0,  2.96,   -4.0 },
};
#define NB (sizeof(bands) / sizeof(bands[0]))
#define NS (NB + 1)		/* + pre-amp shelf */

struct bq { double b0, b1, b2, a1, a2, z1, z2; };

typedef struct {
	LADSPA_Data *in, *out, *preamp;
	double rate, cur_pre;
	struct bq s[NS];
} Eq;

static void bq_set(struct bq *b, int type, double f, double q, double g,
		   double rate)
{
	double A = pow(10.0, g / 40.0), w = 2.0 * M_PI * f / rate;
	double c = cos(w), al = sin(w) / (2.0 * q), sa = 2.0 * sqrt(A) * al;
	double b0, b1, b2, a0, a1, a2;

	if (f >= rate / 2.0) {	/* above Nyquist: pass through */
		b->b0 = 1; b->b1 = b->b2 = b->a1 = b->a2 = 0;
		return;
	}
	switch (type) {
	case HP:
		b0 = (1 + c) / 2; b1 = -(1 + c); b2 = b0;
		a0 = 1 + al; a1 = -2 * c; a2 = 1 - al;
		break;
	case PK:
		b0 = 1 + al * A; b1 = -2 * c; b2 = 1 - al * A;
		a0 = 1 + al / A; a1 = -2 * c; a2 = 1 - al / A;
		break;
	default: /* HS */
		b0 = A * ((A + 1) + (A - 1) * c + sa);
		b1 = -2 * A * ((A - 1) + (A + 1) * c);
		b2 = A * ((A + 1) + (A - 1) * c - sa);
		a0 = (A + 1) - (A - 1) * c + sa;
		a1 = 2 * ((A - 1) - (A + 1) * c);
		a2 = (A + 1) - (A - 1) * c - sa;
		break;
	}
	b->b0 = b0 / a0; b->b1 = b1 / a0; b->b2 = b2 / a0;
	b->a1 = a1 / a0; b->a2 = a2 / a0;
}

static void setup(Eq *e, double pre)
{
	unsigned i;

	/* upstream preL/preR: highshelf 20 Hz, Q 0.707 = broadband gain */
	bq_set(&e->s[0], HS, 20.0, 0.707, pre, e->rate);
	for (i = 0; i < NB; i++)
		bq_set(&e->s[i + 1], bands[i].type, bands[i].f, bands[i].q,
		       bands[i].g, e->rate);
	e->cur_pre = pre;
}

static LADSPA_Handle instantiate(const LADSPA_Descriptor *d, unsigned long rate)
{
	Eq *e = calloc(1, sizeof(*e));

	if (!e)
		return NULL;
	e->rate = rate;
	setup(e, 10.0);
	return e;
}

static void connect_port(LADSPA_Handle h, unsigned long p, LADSPA_Data *d)
{
	Eq *e = h;

	if (p == 0) e->in = d;
	else if (p == 1) e->out = d;
	else if (p == 2) e->preamp = d;
}

static void activate(LADSPA_Handle h)
{
	Eq *e = h;
	unsigned i;

	for (i = 0; i < NS; i++)
		e->s[i].z1 = e->s[i].z2 = 0;
}

static void run(LADSPA_Handle h, unsigned long n)
{
	Eq *e = h;
	unsigned long k;
	unsigned i;

	if (e->preamp && *e->preamp != e->cur_pre)
		setup(e, *e->preamp);
	for (k = 0; k < n; k++) {
		double x = e->in[k];

		for (i = 0; i < NS; i++) {	/* transposed direct form II */
			struct bq *b = &e->s[i];
			double y = b->b0 * x + b->z1;

			b->z1 = b->b1 * x - b->a1 * y + b->z2;
			b->z2 = b->b2 * x - b->a2 * y;
			x = y;
		}
		e->out[k] = (LADSPA_Data)x;
	}
}

static void cleanup(LADSPA_Handle h) { free(h); }

static const LADSPA_PortDescriptor pd[] = {
	LADSPA_PORT_INPUT | LADSPA_PORT_AUDIO,
	LADSPA_PORT_OUTPUT | LADSPA_PORT_AUDIO,
	LADSPA_PORT_INPUT | LADSPA_PORT_CONTROL,
};
static const char *const pn[] = { "In", "Out", "Preamp (dB)" };
static const LADSPA_PortRangeHint ph[] = {
	{ 0, 0, 0 }, { 0, 0, 0 },
	{ LADSPA_HINT_BOUNDED_BELOW | LADSPA_HINT_BOUNDED_ABOVE |
	  LADSPA_HINT_DEFAULT_MAXIMUM, -20, 10 },
};

static const LADSPA_Descriptor desc = {
	.UniqueID = 0x4d4238,	/* "MB8" */
	.Label = "mb81_eq",
	.Properties = LADSPA_PROPERTY_HARD_RT_CAPABLE,
	.Name = "MacBook8,1 speaker EQ",
	.Maker = "macbook81-audio (from thomas-shirley/macbook8.1-speaker-driver)",
	.Copyright = "GPL",
	.PortCount = 3,
	.PortDescriptors = pd,
	.PortNames = pn,
	.PortRangeHints = ph,
	.instantiate = instantiate,
	.connect_port = connect_port,
	.activate = activate,
	.run = run,
	.cleanup = cleanup,
};

const LADSPA_Descriptor *ladspa_descriptor(unsigned long i)
{
	return i == 0 ? &desc : NULL;
}
