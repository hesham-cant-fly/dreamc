// A backslash-newline is deleted before the source is cut into tokens, so it
// joins the pieces on either side into one token, and it is not part of a name.
int ma\
in(void) {
	int spli\
ced = 4;
	return spli\
ced + (1 \
+ 0);
}
