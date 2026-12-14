int control(int n) {
	int sum = 0;
	if (n > 0) {
		sum = 1;
	} else if (n < 0) {
		sum = -1;
	} else {
		sum = 0;
	}
	while (n > 0) {
		n--;
		continue;
	}
	do {
		n++;
	} while (n < 3);
	for (int i = 0; i < 10; i++) {
		if (i == 5) {
			break;
		}
		sum += i;
	}
	for (;;) {
		break;
	}
	switch (n) {
	case 0:
		sum = 10;
		break;
	case 1:
	case 2:
		sum = 20;
		break;
	default:
		goto done;
	}
	{
		int inner = 1;
		sum += inner;
	}
	;
	done:
	return sum;
}
