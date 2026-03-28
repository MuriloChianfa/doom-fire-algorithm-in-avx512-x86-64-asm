NASM := nasm
CC := gcc

TARGET := doom-fire-avx512

ALLEGRO_LIBS := $(shell pkg-config --libs allegro-5 allegro_primitives-5)
ALLEGRO_VER_INT := $(shell pkg-config --modversion allegro-5 | \
  awk -F. '{printf "0x%02x%02x%02x01", $$1, $$2, $$3}')

.PHONY: all run clean

all: $(TARGET)

doom-fire.o: doom-fire.asm
	$(NASM) -f elf64 -DALLEGRO_VERSION_INT=$(ALLEGRO_VER_INT) $< -o $@

$(TARGET): doom-fire.o
	$(CC) -no-pie $< $(ALLEGRO_LIBS) -o $@

run: $(TARGET)
	./$(TARGET)

clean:
	rm -f doom-fire.o $(TARGET)
