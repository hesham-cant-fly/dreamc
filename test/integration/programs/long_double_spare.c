/* The frame keeps a spare area for the long double temporaries an expression
   makes, and it used to be handed out for the whole function: a body with more
   than sixteen of them ran past the area and wrote over the frame. It is now
   handed out again for each statement. */
int main(void) {
	long double total = 0;
	int i;

	for (i = 0; i < 20; i++) {
		long double v = (long double)i - 10;
		long double w = (long double)(v > 1000 ? 1000 : (v < -1000 ? -1000 : v));
		total += w;
	}
	if (total != -10) {
		return 1;
	}
	/* Twenty temporaries in twenty statements, then one statement that needs
	   several at once. */
	total = 0;
	total += (long double)(0 ? (long double)0 : (long double)-0);
	total += (long double)(1 ? (long double)1 : (long double)-1);
	total += (long double)(0 ? (long double)2 : (long double)-2);
	total += (long double)(1 ? (long double)3 : (long double)-3);
	total += (long double)(0 ? (long double)4 : (long double)-4);
	total += (long double)(1 ? (long double)5 : (long double)-5);
	total += (long double)(0 ? (long double)6 : (long double)-6);
	total += (long double)(1 ? (long double)7 : (long double)-7);
	total += (long double)(0 ? (long double)8 : (long double)-8);
	total += (long double)(1 ? (long double)9 : (long double)-9);
	total += (long double)(0 ? (long double)10 : (long double)-10);
	total += (long double)(1 ? (long double)11 : (long double)-11);
	total += (long double)(0 ? (long double)12 : (long double)-12);
	total += (long double)(1 ? (long double)13 : (long double)-13);
	total += (long double)(0 ? (long double)14 : (long double)-14);
	total += (long double)(1 ? (long double)15 : (long double)-15);
	total += (long double)(0 ? (long double)16 : (long double)-16);
	total += (long double)(1 ? (long double)17 : (long double)-17);
	total += (long double)(0 ? (long double)18 : (long double)-18);
	total += (long double)(1 ? (long double)19 : (long double)-19);
	if (total != 10) {
		return 2;
	}
	total = (long double)((long double)1.5 == (long double)1.5) + (long double)((long double)2.5 > (long double)1.5);
	if (total != 2) {
		return 3;
	}
	return 0;
}
