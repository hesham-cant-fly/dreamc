/* A bit-field may fill the whole of its unit: twelve bits of an int unit, and a
   field that reaches into the top byte, need a mask that does not fit in the four
   byte immediate an instruction takes. */
struct wide {
	unsigned a : 12;
	unsigned b : 12;
	unsigned c : 8;
};

struct whole {
	unsigned a : 32;
};

struct padded {
	unsigned char pad;
	int a : 3;
	char tail;
};

int main(void) {
	struct wide w;
	struct whole o;
	struct padded p;

	w.a = 4095;
	w.b = 4095;
	w.c = 255;
	w.a = 1;
	if (w.a != 1 || w.b != 4095 || w.c != 255 || sizeof w != 4) {
		return 1;
	}
	o.a = 4294967295u;
	if (o.a != 4294967295u || sizeof o != 4) {
		return 2;
	}
	p.pad = 9;
	p.a = -2;
	p.tail = 7;
	if (p.pad != 9 || p.a != -2 || p.tail != 7) {
		return 3;
	}
	return 0;
}
