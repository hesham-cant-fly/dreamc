// An address constant may name a member of an object with static storage
// duration, and the distance to it is part of the constant (6.6p9).
struct pair {
	int first;
	int second;
	char tail[3];
};

struct pair value;
int *second = &value.second;
char *last = &value.tail[2];

int main(void) {
	*second = 4;
	*last = 3;
	return value.second + value.tail[2];
}
