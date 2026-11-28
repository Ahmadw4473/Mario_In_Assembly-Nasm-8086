;==============================================================
; enemies.asm : Goombas, Koopas, shells and the mushroom
;   ResetEnemies, UpdateEnemies, MoveWalker, FallEnemy,
;   ShellHits, SpawnMushroom, DrawEnemies, CheckHeroEnemies
; enemy_table holds MAX_ENEMIES records of ENEMY_SIZE bytes;
; fields are read with [bx + E_...]. The mushroom power-up
; uses a free record too (type EN_MUSHROOM).
;
; Walking things (Goomba, Koopa, mushroom, kicked shell) all
; move by E_VX pixels per frame in direction E_DIR and turn
; around at walls.
;==============================================================


;==============================================
; Name     : ResetEnemies
; Purpose  : copy this level's starting records over
;            enemy_table (REP MOVSW)
; Inputs   : cur_level
; Outputs  : enemy_table
; Changes  : none
;==============================================

ResetEnemies:
    push bx
    push cx
    push si
    push di
    push es

    push ds
    pop es
    mov bx, [cur_level]
    shl bx, 1
    mov si, [level_enemies + bx]
    mov di, enemy_table
    mov cx, MAX_ENEMIES * ENEMY_SIZE / 2
    cld
    rep movsw

    pop es
    pop di
    pop si
    pop cx
    pop bx
    ret


;==============================================
; Name     : UpdateEnemies
; Purpose  : one frame for every record:
;            waiting   -> walking when near the screen
;            walking   -> MoveWalker + FallEnemy
;            shell     -> FallEnemy (stands still)
;            moving shell -> MoveWalker + FallEnemy + ShellHits
;            rising mushroom -> up 1 pixel, then walking
;            flat      -> removed after FLAT_FRAMES
;            anything below the screen or far from the camera
;            is removed
; Inputs   : enemy_table, camera_x
; Outputs  : enemy_table
; Changes  : none
;==============================================

UpdateEnemies:
    push ax
    push bx
    push cx

    mov bx, enemy_table
    mov cx, MAX_ENEMIES

.loop:
    cmp word [bx + E_TYPE], EN_NONE
    je .next

    mov ax, [bx + E_STATE]
    cmp ax, ES_WAITING
    je .waiting
    cmp ax, ES_WALKING
    je .walking
    cmp ax, ES_SHELL
    je .shell
    cmp ax, ES_SHELL_MOVE
    je .shell_move
    cmp ax, ES_RISING
    je .rising
    cmp ax, ES_FLAT
    jne .next

    dec word [bx + E_TIMER]     ; flat: count down, then remove
    jnz .next
    jmp .remove

.waiting:
    mov ax, [camera_x]
    add ax, ENEMY_WAKE_X
    cmp [bx + E_X], ax
    jge .next
    mov word [bx + E_STATE], ES_WALKING
    jmp .next

.rising:
    dec word [bx + E_Y]         ; out of the block, 1 pixel a frame
    dec word [bx + E_TIMER]
    jnz .next
    mov word [bx + E_STATE], ES_WALKING
    jmp .next

.shell_move:
    cmp word [bx + E_TIMER], 0  ; kick grace counts down
    je .no_grace
    dec word [bx + E_TIMER]
.no_grace:
    call MoveWalker
    call FallEnemy
    call ShellHits
    jmp .check_out

.walking:
    call MoveWalker
.shell:
    call FallEnemy

.check_out:
    cmp word [bx + E_Y], PIT_Y
    jge .remove
    mov ax, [camera_x]
    sub ax, ENEMY_BEHIND
    cmp [bx + E_X], ax
    jl .remove
    add ax, ENEMY_BEHIND + SCREEN_WIDTH + ENEMY_AHEAD
    cmp [bx + E_X], ax
    jg .remove
    jmp .next

.remove:
    mov word [bx + E_STATE], ES_REMOVED

.next:
    add bx, ENEMY_SIZE
    dec cx
    jnz .loop

    pop cx
    pop bx
    pop ax
    ret


;==============================================
; Name     : MoveWalker
; Purpose  : move one record E_VX pixels in E_DIR; turn
;            around if the tile ahead (mid height) is solid
; Inputs   : BX -> record
; Outputs  : E_X, E_DIR
; Changes  : none
;==============================================

MoveWalker:
    push ax
    push dx

    mov ax, [bx + E_X]
    cmp word [bx + E_DIR], 0
    jne .go_left
    add ax, [bx + E_VX]
    mov dx, ax
    add dx, TILE_SIZE - 1       ; right edge
    jmp .test_wall
.go_left:
    sub ax, [bx + E_VX]
    mov dx, ax                  ; left edge

.test_wall:
    push dx
    mov dx, [bx + E_Y]
    add dx, TILE_SIZE / 2
    push dx
    call IsSolidAt
    jnc .step
    xor word [bx + E_DIR], 1    ; blocked: turn around
    jmp .out
.step:
    mov [bx + E_X], ax

.out:
    pop dx
    pop ax
    ret


;==============================================
; Name     : FallEnemy
; Purpose  : gravity for one record, land on solid tiles
; Inputs   : BX -> record
; Outputs  : E_Y, E_VY
; Changes  : none
;==============================================

FallEnemy:
    push ax
    push dx

    mov ax, [bx + E_VY]
    add ax, GRAVITY
    cmp ax, MAX_FALL
    jle .vy_ok
    mov ax, MAX_FALL
.vy_ok:
    mov [bx + E_VY], ax
    add [bx + E_Y], ax

    mov dx, [bx + E_Y]
    add dx, TILE_SIZE - 1       ; DX = y of the feet
    mov ax, [bx + E_X]
    add ax, HB_LEFT
    push ax
    push dx
    call IsSolidAt
    jc .land
    add ax, HB_RIGHT - HB_LEFT
    push ax
    push dx
    call IsSolidAt
    jnc .out

.land:
    and dx, 0FFF0h
    sub dx, TILE_SIZE
    mov [bx + E_Y], dx
    mov word [bx + E_VY], 0

.out:
    pop dx
    pop ax
    ret


;==============================================
; Name     : ShellHits
; Purpose  : a sliding shell knocks out every Goomba or Koopa
;            it touches (+PTS_SHELL_KILL each)
; Inputs   : BX -> the sliding shell
; Outputs  : enemy_table, score
; Changes  : none
;==============================================

ShellHits:
    push ax
    push cx
    push si

    mov si, enemy_table
    mov cx, MAX_ENEMIES

.loop:
    cmp si, bx
    je .next                    ; not itself
    cmp word [si + E_TYPE], EN_GOOMBA
    je .type_ok
    cmp word [si + E_TYPE], EN_KOOPA
    jne .next
.type_ok:
    mov ax, [si + E_STATE]
    cmp ax, ES_WALKING
    je .state_ok
    cmp ax, ES_SHELL
    je .state_ok
    cmp ax, ES_SHELL_MOVE
    jne .next
.state_ok:
    mov ax, [si + E_X]          ; |dx| < 16 and |dy| < 16
    sub ax, [bx + E_X]
    cmp ax, -(TILE_SIZE - 1)
    jl .next
    cmp ax, TILE_SIZE - 1
    jg .next
    mov ax, [si + E_Y]
    sub ax, [bx + E_Y]
    cmp ax, -(TILE_SIZE - 1)
    jl .next
    cmp ax, TILE_SIZE - 1
    jg .next

    mov word [si + E_STATE], ES_REMOVED
    push word PTS_SHELL_KILL
    call AddScore

.next:
    add si, ENEMY_SIZE
    dec cx
    jnz .loop

    pop si
    pop cx
    pop ax
    ret


;==============================================
; Name     : SpawnMushroom
; Purpose  : put a mushroom in a free record, inside the
;            block it comes out of (it rises, then walks right)
; Inputs   : (stack, pushed in this order) col, row
; Outputs  : CF = 0 spawned, CF = 1 no free record
; Changes  : flags only (ret 4)
;==============================================

SpawnMushroom:
    push bp
    mov bp, sp
    push ax
    push bx
    push cx

    mov bx, enemy_table
    mov cx, MAX_ENEMIES
.find:
    cmp word [bx + E_TYPE], EN_NONE
    je .found
    cmp word [bx + E_STATE], ES_REMOVED
    je .found
    add bx, ENEMY_SIZE
    loop .find
    stc                         ; table full
    jmp .out

.found:
    mov word [bx + E_TYPE], EN_MUSHROOM
    mov word [bx + E_STATE], ES_RISING
    mov ax, [bp+6]
    shl ax, 4
    mov [bx + E_X], ax          ; x = col * 16
    mov ax, [bp+4]
    shl ax, 4
    mov [bx + E_Y], ax          ; y = row * 16 (inside the block)
    mov word [bx + E_VX], MUSHROOM_SPEED
    mov word [bx + E_DIR], 0    ; walks right
    mov word [bx + E_TIMER], MUSH_RISE
    mov word [bx + E_VY], 0
    clc

.out:
    pop cx
    pop bx
    pop ax
    pop bp
    ret 4


;==============================================
; Name     : DrawEnemies
; Purpose  : draw every visible record:
;            Goomba (flips every 8 frames) or flat Goomba,
;            Koopa (faces its direction), shell, mushroom.
;            Drawn before the map, so a rising mushroom is
;            hidden behind its block.
; Inputs   : enemy_table, camera_x, frame_count
; Outputs  : none
; Changes  : none
;==============================================

DrawEnemies:
    push ax
    push bx
    push cx
    push dx
    push si

    mov bx, enemy_table
    mov cx, MAX_ENEMIES

.loop:
    mov ax, [bx + E_STATE]
    cmp ax, ES_WAITING
    je .next
    cmp ax, ES_REMOVED
    je .next
    xor dx, dx                  ; DX = flags

    mov si, spr_mushroom
    cmp word [bx + E_TYPE], EN_MUSHROOM
    je .on_screen

    cmp word [bx + E_TYPE], EN_KOOPA
    jne .goomba
    mov si, spr_shell
    cmp ax, ES_WALKING
    jne .on_screen
    mov si, spr_koopa           ; art faces right
    cmp word [bx + E_DIR], 0
    je .on_screen
    mov dx, FLAG_MIRROR
    jmp .on_screen

.goomba:
    cmp word [bx + E_TYPE], EN_GOOMBA
    jne .next
    mov si, spr_goomba_flat
    cmp ax, ES_FLAT
    je .on_screen
    mov si, spr_goomba
    test word [frame_count], 8
    jz .on_screen
    mov dx, FLAG_MIRROR

.on_screen:
    mov ax, [bx + E_X]
    sub ax, [camera_x]          ; AX = screen x
    cmp ax, -TILE_SIZE
    jle .next
    cmp ax, SCREEN_WIDTH
    jge .next

    push ax
    push word [bx + E_Y]
    push si
    push dx
    call DrawSprite

.next:
    add bx, ENEMY_SIZE
    dec cx
    jnz .loop

    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret


;==============================================
; Name     : CheckHeroEnemies
; Purpose  : Mario against every active record.
;            Mushroom: Mario grows (+1000).
;            Stomp = overlap while falling with the feet above
;            the enemy's middle last frame.
;              Goomba : stomp -> flat (+100), else hurt
;              Koopa  : stomp -> shell (+100), else hurt
;              shell  : touch or stomp -> kicked away (+100)
;              sliding shell: stomp -> stops (+100), else hurt
;            While Mario blinks (hurt_timer) enemies are
;            ignored.
; Inputs   : hero_*, enemy_table
; Outputs  : enemy_table, hero_vy, score; may call HurtHero
; Changes  : none
;==============================================

CheckHeroEnemies:
    push ax
    push bx
    push cx
    push dx

    mov bx, enemy_table
    mov cx, MAX_ENEMIES

.loop:
    cmp word [bx + E_TYPE], EN_NONE
    je .next
    mov ax, [bx + E_STATE]
    cmp ax, ES_WALKING
    je .active
    cmp ax, ES_SHELL
    je .active
    cmp ax, ES_SHELL_MOVE
    jne .next

.active:
    ; -- rectangle overlap: Mario hitbox vs 16x16 record --
    mov ax, [hero_x]
    add ax, HB_LEFT
    mov dx, [bx + E_X]
    add dx, TILE_SIZE - 1
    cmp ax, dx
    jg .next                    ; Mario is right of it

    mov ax, [bx + E_X]
    mov dx, [hero_x]
    add dx, HB_RIGHT
    cmp ax, dx
    jg .next                    ; Mario is left of it

    mov ax, [hero_y]
    mov dx, [bx + E_Y]
    add dx, TILE_SIZE - 1
    cmp ax, dx
    jg .next                    ; Mario is below it

    mov ax, [bx + E_Y]
    mov dx, [hero_y]
    add dx, [hero_h]
    dec dx
    cmp ax, dx
    jg .next                    ; Mario is above it

    ; -- the mushroom is collected, not fought --
    cmp word [bx + E_TYPE], EN_MUSHROOM
    jne .enemy
    mov word [bx + E_STATE], ES_REMOVED
    call GrowHero
    push word PTS_MUSHROOM
    call AddScore
    jmp .next

.enemy:
    cmp word [hurt_timer], 0
    jne .next                   ; blinking: cannot be hurt

    ; -- AL = 1 if this is a stomp --
    xor al, al
    mov dx, [hero_vy]
    cmp dx, 0
    jle .have_stomp             ; not falling
    neg dx
    add dx, [hero_y]
    add dx, [hero_h]            ; DX = feet last frame
    push ax
    mov ax, [bx + E_Y]
    add ax, TILE_SIZE / 2       ; enemy's middle
    cmp dx, ax
    pop ax
    jg .have_stomp
    mov al, 1
.have_stomp:

    mov dx, [bx + E_STATE]
    cmp dx, ES_SHELL
    je .kick
    test al, al
    jz .hurt

    ; -- stomp --
    mov word [hero_vy], STOMP_BOUNCE
    push word PTS_STOMP
    call AddScore
    cmp word [bx + E_TYPE], EN_GOOMBA
    jne .to_shell
    mov word [bx + E_STATE], ES_FLAT
    mov word [bx + E_TIMER], FLAT_FRAMES
    jmp .next
.to_shell:                      ; Koopa or sliding shell -> still shell
    mov word [bx + E_STATE], ES_SHELL
    mov word [bx + E_VX], 0
    jmp .next

.kick:
    test al, al
    jz .kick_dir
    mov word [hero_vy], STOMP_BOUNCE
.kick_dir:
    mov ax, [hero_x]            ; Mario left of the shell -> right
    cmp ax, [bx + E_X]
    mov word [bx + E_DIR], 0    ; (MOV keeps the flags)
    jl .kicked
    mov word [bx + E_DIR], 1
.kicked:
    mov word [bx + E_STATE], ES_SHELL_MOVE
    mov word [bx + E_VX], SHELL_SPEED
    mov word [bx + E_TIMER], KICK_GRACE
    push word PTS_KICK
    call AddScore
    jmp .next

.hurt:
    cmp dx, ES_SHELL_MOVE       ; just kicked: no harm yet
    jne .do_hurt
    cmp word [bx + E_TIMER], 0
    jne .next
.do_hurt:
    call HurtHero
    cmp byte [game_state], ST_PLAYING
    jne .out                    ; Mario died: stop checking

.next:
    add bx, ENEMY_SIZE
    dec cx
    jnz .loop

.out:
    pop dx
    pop cx
    pop bx
    pop ax
    ret
