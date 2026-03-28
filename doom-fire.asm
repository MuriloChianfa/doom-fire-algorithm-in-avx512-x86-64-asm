default rel

; Constants

FIRE_WIDTH            equ 60
FIRE_HEIGHT           equ 30
FIRE_PIXELS           equ FIRE_WIDTH * FIRE_HEIGHT
FIRE_ACTIVE_PIXELS    equ FIRE_WIDTH * (FIRE_HEIGHT - 1)
FIRE_LEVELS           equ 37
FIRE_MAX_INTENSITY    equ 36
FIRE_SOURCE_INTENSITY equ FIRE_MAX_INTENSITY
FRAME_RATE            equ 30
RENDER_SCALE          equ 16
WIND_MAX_DECAY        equ 3
DISPLAY_W             equ FIRE_WIDTH * RENDER_SCALE
DISPLAY_H             equ FIRE_HEIGHT * RENDER_SCALE

SIGINT                equ 2
SIGTERM               equ 15
AL_EVENT_DISPLAY_CLOSE equ 42
SYS_WRITE             equ 1

%ifndef ALLEGRO_VERSION_INT
%define ALLEGRO_VERSION_INT 0x05020901
%endif

; External functions

extern al_install_system
extern al_init_primitives_addon
extern al_create_display
extern al_destroy_display
extern al_create_event_queue
extern al_destroy_event_queue
extern al_register_event_source
extern al_get_display_event_source
extern al_get_next_event
extern al_map_rgb
extern al_draw_filled_rectangle
extern al_clear_to_color
extern al_flip_display
extern al_rest
extern al_shutdown_primitives_addon

; External Functions

extern malloc
extern free
extern memset
extern signal
extern time
extern atexit

section .data

doom_palette:
    db   7,  7,  7
    db  31,  7,  7
    db  47, 15,  7
    db  71, 15,  7
    db  87, 23,  7
    db 103, 31,  7
    db 119, 31,  7
    db 143, 39,  7
    db 159, 47,  7
    db 175, 63,  7
    db 191, 71,  7
    db 199, 71,  7
    db 223, 79,  7
    db 223, 87,  7
    db 223, 87,  7
    db 215, 95,  7
    db 215, 95,  7
    db 215,103, 15
    db 207,111, 15
    db 207,119, 15
    db 207,127, 15
    db 207,135, 23
    db 199,135, 23
    db 199,143, 23
    db 199,151, 31
    db 191,159, 31
    db 191,159, 31
    db 191,167, 39
    db 191,167, 39
    db 191,175, 47
    db 183,175, 47
    db 183,183, 47
    db 183,183, 55
    db 207,207,111
    db 223,223,159
    db 239,239,199
    db 255,255,255

err_avx512:     db "CPU does not support AVX-512F/BW/VL.", 10
err_avx512_len  equ $ - err_avx512

err_allegro:    db "Failed to initialize Allegro.", 10
err_allegro_len equ $ - err_allegro

err_prims:      db "Failed to initialize Allegro primitives addon.", 10
err_prims_len   equ $ - err_prims

err_display:    db "Failed to create display.", 10
err_display_len equ $ - err_display

err_queue:      db "Failed to create event queue.", 10
err_queue_len   equ $ - err_queue

err_alloc:      db "Failed to allocate fire buffers.", 10
err_alloc_len   equ $ - err_alloc

frame_time:     dq 0.03333333333333333
render_scale_f: dd 16.0

rng_state:      dd 0xC0FFEE11
running:        dd 1

section .bss

; ALLEGRO_COLOR structs
colors: resb FIRE_LEVELS * 16

section .text

global main

; int (*)(void (*)(void))
atexit_wrapper:
    jmp atexit wrt ..plt

handle_signal:
    mov dword [rel running], 0
    ret

; Returns 1 if AVX-512F + BW + VL are usable, 0 otherwise.
; Checks CPUID leaf 7 AND OS support via XGETBV.
cpu_supports_avx512:
    push rbx

    xor eax, eax
    cpuid
    cmp eax, 7
    jb .no

    mov eax, 1
    cpuid
    test ecx, 1 << 27          ; OSXSAVE
    jz .no

    xor ecx, ecx
    xgetbv
    and eax, 0xE6              ; bits 1,2,5,6,7 = SSE+AVX+AVX512 state
    cmp eax, 0xE6
    jne .no

    mov eax, 7
    xor ecx, ecx
    cpuid
    and ebx, (1 << 16) | (1 << 30) | (1 << 31)
    cmp ebx, (1 << 16) | (1 << 30) | (1 << 31)
    jne .no

    mov eax, 1
    pop rbx
    ret
.no:
    xor eax, eax
    pop rbx
    ret

fire_rng_seed:
    test edi, edi
    jz .skip
    mov [rel rng_state], edi
.skip:
    ret

fill_random_decay:
    push rbx
    push r12
    push r13
    push r14

    mov  r12, rdi              ; decay buffer
    mov  r13d, esi             ; count
    movzx r14d, dl             ; max_decay
    inc  r14d                  ; range = max_decay + 1
    xor  ebx, ebx             ; i = 0

.loop:
    cmp ebx, r13d
    jge .done

    ; xorshift32
    mov eax, [rel rng_state]
    mov ecx, eax
    shl ecx, 13
    xor eax, ecx
    mov ecx, eax
    shr ecx, 17
    xor eax, ecx
    mov ecx, eax
    shl ecx, 5
    xor eax, ecx
    mov [rel rng_state], eax

    xor edx, edx
    div r14d                   ; edx = eax % range
    mov byte [r12 + rbx], dl

    inc ebx
    jmp .loop

.done:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

set_fire_source:
    movzx r8d, cl              ; save intensity (4th arg in cl)
    mov eax, edx
    dec eax                    ; height - 1
    imul eax, esi              ; width * (height - 1)
    add rdi, rax               ; buffer + offset
    mov eax, r8d               ; al = intensity
    mov ecx, esi               ; count = width
    rep stosb
    ret

fire_step_avx512:
    test rcx, rcx
    jle .done

.loop64:
    cmp rcx, 64
    jb .tail

    vmovdqu8 zmm0, [rdi]
    vmovdqu8 zmm1, [rdx]
    vpsubusb zmm0, zmm0, zmm1
    vmovdqu8 [rsi], zmm0

    add rdi, 64
    add rsi, 64
    add rdx, 64
    sub rcx, 64
    jmp .loop64

.tail:
    test rcx, rcx
    jz .done

.tail_loop:
    mov al, [rdi]
    mov r8b, [rdx]
    sub al, r8b
    jnc .store
    xor al, al

.store:
    mov [rsi], al
    inc rdi
    inc rsi
    inc rdx
    dec rcx
    jnz .tail_loop

.done:
    vzeroupper
    ret

; System V AMD64 return convention:
;   xmm0 = {r, g}  (low 64 bits)
;   xmm1 = {b, a}  (low 64 bits)
build_palette_colors:
    push rbx
    push r12
    sub  rsp, 8                ; 16-byte stack alignment

    lea r12, [rel doom_palette]
    xor ebx, ebx              ; i = 0

.loop:
    cmp ebx, FIRE_LEVELS
    jge .done

    lea eax, [rbx + rbx*2]    ; i * 3
    movzx edi, byte [r12 + rax]
    movzx esi, byte [r12 + rax + 1]
    movzx edx, byte [r12 + rax + 2]
    call al_map_rgb wrt ..plt

    mov eax, ebx
    shl eax, 4                ; i * 16
    lea rcx, [rel colors]
    movsd [rcx + rax], xmm0       ; store {r, g}
    movsd [rcx + rax + 8], xmm1   ; store {b, a}

    inc ebx
    jmp .loop

.done:
    add rsp, 8
    pop r12
    pop rbx
    ret

;   xmm0=x1, xmm1=y1, xmm2=x2, xmm3=y2, xmm4={r,g}, xmm5={b,a}
render_fire:
    push rbp
    mov  rbp, rsp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub  rsp, 8                ; 16-byte stack alignment

    mov  r12, rdi              ; buffer
    mov  r13, rsi              ; colors array
    xor  r14d, r14d            ; y = 0

.y_loop:
    cmp  r14d, FIRE_HEIGHT
    jge  .done
    xor  r15d, r15d            ; x = 0

.x_loop:
    cmp  r15d, FIRE_WIDTH
    jge  .next_y

    mov  eax, r14d             ; idx = y * FIRE_WIDTH + x
    imul eax, FIRE_WIDTH
    add  eax, r15d

    movzx eax, byte [r12 + rax] ; clamp intensity to FIRE_MAX_INTENSITY
    cmp  eax, FIRE_MAX_INTENSITY
    jbe  .no_clamp
    mov  eax, FIRE_MAX_INTENSITY
.no_clamp:

    shl eax, 4                ; color offset = intensity * 16
    mov ebx, eax

    mov  eax, r15d             ; x0 = (float)(x * RENDER_SCALE)
    shl  eax, 4
    cvtsi2ss xmm0, eax

    mov  eax, r14d             ; y0 = (float)(y * RENDER_SCALE)
    shl  eax, 4
    cvtsi2ss xmm1, eax

    movss xmm2, xmm0          ; x1 = x0 + RENDER_SCALE
    addss xmm2, [rel render_scale_f]

    movss xmm3, xmm1          ; y1 = y0 + RENDER_SCALE
    addss xmm3, [rel render_scale_f]

    movsd xmm4, [r13 + rbx]       ; ALLEGRO_COLOR {r, g}
    movsd xmm5, [r13 + rbx + 8]   ; ALLEGRO_COLOR {b, a}

    call al_draw_filled_rectangle wrt ..plt

    inc r15d
    jmp .x_loop

.next_y:
    inc r14d
    jmp .y_loop

.done:
    add rsp, 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret

;   rbx  = ALLEGRO_DISPLAY *
;   r12  = ALLEGRO_EVENT_QUEUE *
;   r13  = current fire buffer (ping)
;   r14  = next fire buffer (pong)
;   r15  = decay buffer
main:
    push rbp
    mov  rbp, rsp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub  rsp, 152

    mov  edi, SIGINT                       ; Signal handlers
    lea  rsi, [rel handle_signal]
    call signal wrt ..plt

    mov  edi, SIGTERM
    lea  rsi, [rel handle_signal]
    call signal wrt ..plt

    call cpu_supports_avx512               ; AVX-512 check
    test eax, eax
    jnz  .avx_ok

    mov  eax, SYS_WRITE
    mov  edi, 2
    lea  rsi, [rel err_avx512]
    mov  edx, err_avx512_len
    syscall
    mov  eax, 1
    jmp  .return

.avx_ok:
    mov  edi, ALLEGRO_VERSION_INT
    lea  rsi, [rel atexit_wrapper]
    call al_install_system wrt ..plt
    test eax, eax
    jnz  .al_ok

    mov  eax, SYS_WRITE
    mov  edi, 2
    lea  rsi, [rel err_allegro]
    mov  edx, err_allegro_len
    syscall
    mov  eax, 1
    jmp  .return

.al_ok:
    call al_init_primitives_addon wrt ..plt
    test eax, eax
    jnz  .prim_ok

    mov  eax, SYS_WRITE
    mov  edi, 2
    lea  rsi, [rel err_prims]
    mov  edx, err_prims_len
    syscall
    mov  eax, 1
    jmp  .return

.prim_ok:
    mov  edi, DISPLAY_W                    ; Create display
    mov  esi, DISPLAY_H
    call al_create_display wrt ..plt
    test rax, rax
    jnz  .disp_ok

    mov  eax, SYS_WRITE
    mov  edi, 2
    lea  rsi, [rel err_display]
    mov  edx, err_display_len
    syscall
    mov  eax, 1
    jmp  .return

.disp_ok:
    mov  rbx, rax                          ; rbx = display

    call al_create_event_queue wrt ..plt   ; Create event queue
    test rax, rax
    jnz  .q_ok

    mov  eax, SYS_WRITE
    mov  edi, 2
    lea  rsi, [rel err_queue]
    mov  edx, err_queue_len
    syscall
    mov  rdi, rbx
    call al_destroy_display wrt ..plt
    mov  eax, 1
    jmp  .return

.q_ok:
    mov  r12, rax                          ; r12 = queue

    mov  rdi, rbx                          ; Register display close events
    call al_get_display_event_source wrt ..plt
    mov  rdi, r12
    mov  rsi, rax
    call al_register_event_source wrt ..plt

    ; Allocate fire buffers
    mov  qword [rsp + 128], 0
    mov  qword [rsp + 136], 0
    xor  r15d, r15d

    mov  edi, FIRE_PIXELS
    call malloc wrt ..plt
    test rax, rax
    jz   .alloc_fail
    mov  r13, rax
    mov  [rsp + 128], rax

    mov  edi, FIRE_PIXELS
    call malloc wrt ..plt
    test rax, rax
    jz   .alloc_fail
    mov  r14, rax
    mov  [rsp + 136], rax

    mov  edi, FIRE_ACTIVE_PIXELS
    call malloc wrt ..plt
    test rax, rax
    jz   .alloc_fail
    mov  r15, rax

    mov  rdi, r13                          ; Zero buffers
    xor  esi, esi
    mov  edx, FIRE_PIXELS
    call memset wrt ..plt

    mov  rdi, r14
    xor  esi, esi
    mov  edx, FIRE_PIXELS
    call memset wrt ..plt

    xor  edi, edi                          ; Seed PRNG
    call time wrt ..plt
    mov  edi, eax
    call fire_rng_seed

    mov  rdi, r13                          ; Ignite bottom row of buffer_a
    mov  esi, FIRE_WIDTH
    mov  edx, FIRE_HEIGHT
    mov  ecx, FIRE_SOURCE_INTENSITY
    call set_fire_source

    call build_palette_colors              ; Convert palette to ALLEGRO_COLORs

; Main loop
.main_loop:
    cmp  dword [rel running], 0
    je   .cleanup

.poll:                                     ; Poll events
    mov  rdi, r12
    lea  rsi, [rsp]
    call al_get_next_event wrt ..plt
    test eax, eax
    jz   .poll_done

    cmp  dword [rsp], AL_EVENT_DISPLAY_CLOSE
    jne  .poll
    mov  dword [rel running], 0
    jmp  .poll

.poll_done:                                ; Simulation step
    mov  rdi, r15
    mov  esi, FIRE_ACTIVE_PIXELS
    mov  edx, WIND_MAX_DECAY
    call fill_random_decay

    lea  rdi, [r13 + FIRE_WIDTH]
    mov  rsi, r14
    mov  rdx, r15
    mov  ecx, FIRE_ACTIVE_PIXELS
    call fire_step_avx512

    mov  rdi, r14
    mov  esi, FIRE_WIDTH
    mov  edx, FIRE_HEIGHT
    mov  ecx, FIRE_SOURCE_INTENSITY
    call set_fire_source

    xor  edi, edi                          ; Render
    xor  esi, esi
    xor  edx, edx
    call al_map_rgb wrt ..plt
    call al_clear_to_color wrt ..plt

    mov  rdi, r14
    lea  rsi, [rel colors]
    call render_fire

    call al_flip_display wrt ..plt

    xchg r13, r14                          ; Swap ping/pong buffers

    movsd xmm0, [rel frame_time]           ; Frame pacing
    call al_rest wrt ..plt

    jmp  .main_loop

.cleanup:
    mov  rdi, [rsp + 128]
    call free wrt ..plt
    mov  rdi, [rsp + 136]
    call free wrt ..plt
    mov  rdi, r15
    call free wrt ..plt
    mov  rdi, r12
    call al_destroy_event_queue wrt ..plt
    mov  rdi, rbx
    call al_destroy_display wrt ..plt
    call al_shutdown_primitives_addon wrt ..plt
    xor  eax, eax
    jmp  .return

.alloc_fail:
    mov  eax, SYS_WRITE
    mov  edi, 2
    lea  rsi, [rel err_alloc]
    mov  edx, err_alloc_len
    syscall

    mov  rdi, [rsp + 128]
    call free wrt ..plt
    mov  rdi, [rsp + 136]
    call free wrt ..plt
    mov  rdi, r15
    call free wrt ..plt
    mov  rdi, r12
    call al_destroy_event_queue wrt ..plt
    mov  rdi, rbx
    call al_destroy_display wrt ..plt
    mov  eax, 1

.return:
    add  rsp, 152
    pop  r15
    pop  r14
    pop  r13
    pop  r12
    pop  rbx
    pop  rbp
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
