// Tentative definitions (6.9.2) and composite types (6.2.7): a declaration may be
// repeated, and the object is one object, zero initialized, of the size the last
// declaration that gives one names.
int counter;
int counter;
extern int later;
int later = 5;
int sizes[];
int sizes[3];

int main(void) {
	if (counter != 0) return 1;
	counter = 2;
	if (counter != 2) return 2;
	if (later != 5) return 3;
	if (sizeof sizes != 12) return 4;
	if (sizes[2] != 0) return 5;
	return 0;
}
