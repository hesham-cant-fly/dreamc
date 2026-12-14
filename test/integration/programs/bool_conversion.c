_Bool g = 2;
int main(void) { _Bool b = 2; if (b != 1) return 1; _Bool c = 0; if (c != 0) return 2; _Bool d = (int)5; if (d != 1) return 3; if (g != 1) return 4; b = 0; if (b != 0) return 5; b = 7; if (b != 1) return 6; return 0; }
