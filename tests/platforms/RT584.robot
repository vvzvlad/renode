*** Variables ***
${FLASH}                            0x10000000
${SRAM}                             0x30000000
${UART1}                            0x50013000
${RESET_HANDLER}                    0x10000100
${COUNTER}                          0x30001000

${DATA}                             0x00
${INTERRUPT_ENABLE}                 0x04
${LINE_CONTROL}                     0x0C
${LINE_STATUS}                      0x14
${INTERRUPT_STATUS}                 0x1C
${DIVISOR}                          0x20
${FRACTIONAL_DIVISOR}               0x24
${ENABLE}                           0x30
${DMA_TX_ADDRESS}                   0x3C
${DMA_TX_LENGTH}                    0x40
${DMA_TX_BYTES_LEFT}                0x48
${DMA_TX_ENABLE}                    0x50

${DATA_READY}                       0x01
${OVERRUN_ERROR}                    0x02
${LINE_ERRORS}                      0x1E
${FIFO_EMPTY}                       0x20
${TRANSMITTER_EMPTY}                0x40

${RECEIVED_DATA_INTERRUPT}          0x01
${LINE_ERROR_INTERRUPT}             0x04
${DMA_TX_INTERRUPT}                 0x40

${GPIO_LEVELS}                      0x00
${GPIO_SET_HIGH}                    0x00
${GPIO_INTERRUPT_STATUS}            0x04
${GPIO_SET_LOW}                     0x04
${GPIO_SET_OUTPUT}                  0x08
${GPIO_SET_INPUT}                   0x0C
${GPIO_OUTPUT_LATCH}                0x0C
${GPIO_ENABLE_INTERRUPT}            0x10
${GPIO_DISABLE_INTERRUPT}           0x14
${GPIO_EDGE_TRIGGERED}              0x18
${GPIO_LEVEL_TRIGGERED}             0x1C
${GPIO_ACTIVE_HIGH}                 0x20
${GPIO_BOTH_EDGES}                  0x28
${GPIO_CLEAR_INTERRUPT}             0x30
${GPIO_ENABLE_INPUT}                0x38
${GPIO_DISABLE_INPUT}               0x3C
${GPIO_PULLS_8_TO_15}               0x24

${TIMER_LOAD}                       0x00
${TIMER_VALUE}                      0x04
${TIMER_CONTROL}                    0x08
${TIMER_CLEAR}                      0x0C
# Enabled, with the interrupt
${TIMER_FREE_RUNNING}               0xA0
${TIMER_PERIODIC}                   0xE0

${AIRCR}                            0xE000ED0C
${NVIC_PENDING}                     0xE000E200
${RESET_CAUSE}                      0x00
${CLEAR_RESET_CAUSE}                0x04
${RETENTION}                        0x10

${WATCHDOG_WINDOW}                  0x00
${WATCHDOG_VALUE}                   0x04
${WATCHDOG_CONTROL}                 0x08
${WATCHDOG_KICK}                    0x0C
${WATCHDOG_PRESCALE}                0x20

${RTC_ALARM}                        0x20
${RTC_INTERRUPT_CONTROL}            0x38
${RTC_INTERRUPT_STATUS}             0x3C
${RTC_INTERRUPT_CLEAR}              0x40
${RTC_LOAD}                         0x44
${RTC_MILLISECOND}                  0x48
${RTC_ALARM_MILLISECOND}            0x4C
${RTC_COMBINED_INTERRUPT}           0x40

${FIFO_SIZE}                        32
# 115200 8N1: 10 bits of 34 6/8 * 8 cycles of 32 MHz
${FRAME_US}                         86.875

*** Keywords ***
Create Machine
    [Arguments]                     ${overrides}=${EMPTY}
    Execute Command                 mach create "rt584"
    Execute Command                 machine LoadPlatformDescriptionFromString 'using "platforms/cpus/rt584.repl"${\n}${overrides}'

Create Machine With Connected UARTs
    Create Machine
    Boot Program                    loop: b loop
    # The hub delivers characters at the end of a quantum
    Execute Command                 emulation SetGlobalQuantum "0.000010"
    Execute Command                 emulation CreateUARTHub "hub"
    Execute Command                 connector Connect uart1 hub
    Execute Command                 connector Connect uart2 hub
    Configure UART                  uart1
    Configure UART                  uart2

Configure UART
    [Arguments]                     ${uart}  ${dlx}=34  ${fdl}=6  ${lcr}=0x03
    Execute Command                 ${uart} WriteDoubleWord ${DIVISOR} ${dlx}
    Execute Command                 ${uart} WriteDoubleWord ${FRACTIONAL_DIVISOR} ${fdl}
    Execute Command                 ${uart} WriteDoubleWord ${LINE_CONTROL} ${lcr}
    Execute Command                 ${uart} WriteDoubleWord ${ENABLE} 1

Boot Program
    [Arguments]                     ${program}
    Execute Command                 cpu InitVectorTableOffset ${FLASH}
    Execute Command                 sysbus WriteDoubleWord ${FLASH} ${{ ${SRAM} + 0x1000 }}
    Execute Command                 sysbus WriteDoubleWord ${{ ${FLASH} + 4 }} ${{ ${RESET_HANDLER} + 1 }}
    Execute Command                 cpu AssembleBlock ${RESET_HANDLER} """${program}"""

Run For Frames
    [Arguments]                     ${frames}
    ${seconds}=                     Evaluate  "{:.9f}".format(${frames} * ${FRAME_US} / 1e6)
    Execute Command                 emulation RunFor "${seconds}"

Register Should Be
    [Arguments]                     ${uart}  ${register}  ${expected}
    ${value}=                       Execute Command  ${uart} ReadDoubleWord ${register}
    Should Be Equal As Integers     ${value}  ${expected}

Line Status Bits Should Be
    [Arguments]                     ${uart}  ${mask}  ${expected}
    ${value}=                       Execute Command  ${uart} ReadDoubleWord ${LINE_STATUS}
    Should Be Equal As Integers     ${{ int($value, 0) & ${mask} }}  ${expected}

Interrupt Should Be Set
    [Arguments]                     ${uart}
    ${state}=                       Execute Command  ${uart} IRQ
    Should Contain                  ${state}  GPIO: set

Interrupt Should Be Unset
    [Arguments]                     ${uart}
    ${state}=                       Execute Command  ${uart} IRQ
    Should Contain                  ${state}  GPIO: unset

Frame Should Take
    [Arguments]                     ${dlx}  ${fdl}  ${lcr}  ${microseconds}
    Execute Command                 machine Reset
    Configure UART                  uart1  ${dlx}  ${fdl}  ${lcr}
    Configure UART                  uart2  ${dlx}  ${fdl}  ${lcr}

    Execute Command                 uart1 WriteDoubleWord ${DATA} 0xA5
    Line Status Bits Should Be      uart1  ${{ ${FIFO_EMPTY} | ${TRANSMITTER_EMPTY} }}  ${FIFO_EMPTY}
    Execute Command                 emulation RunFor "${{ "{:.6f}".format((${microseconds} - 1) / 1e6) }}"
    Line Status Bits Should Be      uart1  ${TRANSMITTER_EMPTY}  0
    Line Status Bits Should Be      uart2  ${DATA_READY}  0

    Execute Command                 emulation RunFor "0.000002"
    Line Status Bits Should Be      uart1  ${TRANSMITTER_EMPTY}  ${TRANSMITTER_EMPTY}
    Line Status Bits Should Be      uart2  ${DATA_READY}  ${DATA_READY}
    Register Should Be              uart2  ${DATA}  0xA5
    Line Status Bits Should Be      uart2  ${DATA_READY}  0

Count Polls Of Line Status In Millisecond
    ${program}=                     Catenate  SEPARATOR=\n
    ...                             ldr r0, =${{ ${UART1} + ${LINE_STATUS} }}
    ...                             ldr r1, =${COUNTER}
    ...                             movs r2, #0
    ...                             loop:
    ...                             ldr r3, [r0]
    ...                             adds r2, #1
    ...                             str r2, [r1]
    ...                             b loop
    Boot Program                    ${program}
    Execute Command                 emulation RunFor "0.001"
    ${polls}=                       Execute Command  sysbus ReadDoubleWord ${COUNTER}
    RETURN                          ${{ int($polls, 0) }}

Interrupt Should Be Unset After Clearing
    [Arguments]                     ${peripheral}  ${register}  ${value}
    Execute Command                 ${peripheral} WriteDoubleWord ${register} ${value}
    Interrupt Should Be Unset       ${peripheral}

Run For Milliseconds
    [Arguments]                     ${milliseconds}
    Execute Command                 emulation RunFor "${{ "{:.9f}".format(${milliseconds} / 1e3) }}"

Reset Should Leave
    [Arguments]                     ${command}  ${cause}  ${retained}  ${outputs}
    Execute Command                 dpd WriteDoubleWord ${CLEAR_RESET_CAUSE} 1
    Execute Command                 dpd WriteDoubleWord ${RETENTION} 0x415A5550
    Execute Command                 gpio WriteDoubleWord ${GPIO_SET_OUTPUT} 1
    Register Should Be              dpd  ${RESET_CAUSE}  0x700
    Execute Command                 ${command}
    Run For Milliseconds            1
    Register Should Be              dpd  ${RESET_CAUSE}  ${cause}
    Register Should Be              dpd  ${RETENTION}  ${retained}
    Register Should Be              gpio  ${GPIO_SET_OUTPUT}  ${outputs}

# Units are given from the year to the second
Write Date
    [Arguments]                     ${register}  @{units}
    FOR  ${index}  ${unit}  IN ENUMERATE  @{units}
        Execute Command             rtc WriteDoubleWord ${{ ${register} + 4 * (5 - ${index}) }} ${unit}
    END

Set Calendar
    [Arguments]                     @{units}  ${millisecond}=0
    Write Date                      0  @{units}
    Execute Command                 rtc WriteDoubleWord ${RTC_MILLISECOND} ${millisecond}
    Execute Command                 rtc WriteDoubleWord ${RTC_LOAD} 1

Calendar Should Be
    [Arguments]                     @{units}
    FOR  ${index}  ${unit}  IN ENUMERATE  @{units}
        Register Should Be          rtc  ${{ 4 * (5 - ${index}) }}  ${unit}
    END

*** Test Cases ***
Core Should Boot From Flash And Print On UART
    Create Machine
    Create Terminal Tester          sysbus.uart1  defaultPauseEmulation=true
    ${program}=                     Catenate  SEPARATOR=\n
    ...                             b start
    ...                             message: .asciz \"Hello from RT584\\n\"
    ...                             .align 2
    ...                             start:
    ...                             ldr r0, =${UART1}
    ...                             movs r1, #34
    ...                             str r1, [r0, #${DIVISOR}]
    ...                             movs r1, #3
    ...                             str r1, [r0, #${LINE_CONTROL}]
    ...                             movs r1, #1
    ...                             str r1, [r0, #${ENABLE}]
    ...                             adr r2, message
    ...                             next:
    ...                             ldrb r1, [r2], #1
    ...                             cbz r1, end
    ...                             str r1, [r0, #${DATA}]
    ...                             wait:
    ...                             ldr r3, [r0, #${LINE_STATUS}]
    ...                             tst r3, #${TRANSMITTER_EMPTY}
    ...                             beq wait
    ...                             b next
    ...                             end: b end
    Boot Program                    ${program}

    Wait For Line On Uart           Hello from RT584

UART Character Should Take Its Time On The Line
    Create Machine With Connected UARTs

    # 19200 8E1
    Frame Should Take               208  3  0x1B  573.031
    # 115200 8N1
    Frame Should Take               34  6  0x03  86.875
    # 115200 8E1
    Frame Should Take               34  6  0x1B  95.563
    # 115200 8N2
    Frame Should Take               34  6  0x07  95.563

UART Should Transmit By DMA
    Create Machine With Connected UARTs
    FOR  ${i}  IN RANGE  40
        Execute Command             sysbus WriteByte ${{ ${SRAM} + ${i} }} ${i}
    END
    Execute Command                 uart1 WriteDoubleWord ${INTERRUPT_ENABLE} ${DMA_TX_INTERRUPT}
    Execute Command                 uart1 WriteDoubleWord ${DMA_TX_ADDRESS} ${SRAM}
    Execute Command                 uart1 WriteDoubleWord ${DMA_TX_LENGTH} 40
    Execute Command                 uart1 WriteDoubleWord ${DMA_TX_ENABLE} 1

    # One character is being sent, the FIFO holds the next 32
    Register Should Be              uart1  ${DMA_TX_BYTES_LEFT}  7
    Run For Frames                  6.5
    Register Should Be              uart1  ${DMA_TX_BYTES_LEFT}  1
    Interrupt Should Be Unset       uart1

    Run For Frames                  1
    Register Should Be              uart1  ${DMA_TX_BYTES_LEFT}  0
    Register Should Be              uart1  ${INTERRUPT_STATUS}  ${DMA_TX_INTERRUPT}
    Interrupt Should Be Set         uart1
    Execute Command                 uart1 WriteDoubleWord ${INTERRUPT_STATUS} ${DMA_TX_INTERRUPT}
    Interrupt Should Be Unset       uart1
    FOR  ${i}  IN RANGE  7
        Register Should Be          uart2  ${DATA}  ${i}
    END

    Run For Frames                  32
    Line Status Bits Should Be      uart1  ${TRANSMITTER_EMPTY}  0
    Run For Frames                  1
    Line Status Bits Should Be      uart1  ${TRANSMITTER_EMPTY}  ${TRANSMITTER_EMPTY}
    FOR  ${i}  IN RANGE  7  39
        Register Should Be          uart2  ${DATA}  ${i}
    END

UART Should Receive At The Pace Of The Line
    Create Machine With Connected UARTs
    Execute Command                 uart1 WriteDoubleWord ${INTERRUPT_ENABLE} ${RECEIVED_DATA_INTERRUPT}
    FOR  ${character}  IN  0x11  0x22  0x33
        Execute Command             uart1 WriteChar ${character}
    END

    Register Should Be              uart1  ${DATA}  0x11
    Line Status Bits Should Be      uart1  ${DATA_READY}  0
    Interrupt Should Be Unset       uart1

    Run For Frames                  0.9
    Line Status Bits Should Be      uart1  ${DATA_READY}  0
    Run For Frames                  0.2
    Register Should Be              uart1  ${INTERRUPT_STATUS}  ${RECEIVED_DATA_INTERRUPT}
    Interrupt Should Be Set         uart1
    # The interrupt lasts as long as the FIFO holds any character
    Execute Command                 uart1 WriteDoubleWord ${INTERRUPT_STATUS} ${RECEIVED_DATA_INTERRUPT}
    Interrupt Should Be Set         uart1

    Run For Frames                  1
    Register Should Be              uart1  ${DATA}  0x22
    Interrupt Should Be Set         uart1
    Register Should Be              uart1  ${DATA}  0x33
    Interrupt Should Be Unset       uart1

UART Should Report Overrun
    Create Machine With Connected UARTs
    Execute Command                 uart1 WriteDoubleWord ${INTERRUPT_ENABLE} ${LINE_ERROR_INTERRUPT}
    FOR  ${i}  IN RANGE  ${{ ${FIFO_SIZE} + 1 }}
        Execute Command             uart1 WriteChar ${i}
    END

    Run For Frames                  ${{ ${FIFO_SIZE} - 0.5 }}
    Line Status Bits Should Be      uart1  ${OVERRUN_ERROR}  0
    Interrupt Should Be Unset       uart1
    Run For Frames                  1
    Line Status Bits Should Be      uart1  ${OVERRUN_ERROR}  ${OVERRUN_ERROR}
    Interrupt Should Be Set         uart1

    Execute Command                 uart1 WriteDoubleWord ${INTERRUPT_STATUS} ${LINE_ERROR_INTERRUPT}
    Execute Command                 uart1 WriteDoubleWord ${LINE_STATUS} ${LINE_ERRORS}
    Line Status Bits Should Be      uart1  ${OVERRUN_ERROR}  0
    Interrupt Should Be Unset       uart1
    FOR  ${i}  IN RANGE  ${FIFO_SIZE}
        Register Should Be          uart1  ${DATA}  ${i}
    END
    Line Status Bits Should Be      uart1  ${DATA_READY}  0

Core Should Poll UART Without Skipping Time By Default
    Create Machine
    ${polls}=                       Count Polls Of Line Status In Millisecond
    Should Be True                  ${polls} > 1000

Core Should Skip Time When Polling UART
    Create Machine                  uart1: { pollingSkipMicroseconds: 20 }
    ${polls}=                       Count Polls Of Line Status In Millisecond
    Should Be True                  40 <= ${polls} <= 51

System Control Should Identify Chip
    Create Machine

    Register Should Be              sysctrl  0x00  0x05840001

GPIO Output Should Follow Its Latch
    Create Machine                  led: Miscellaneous.LED @ gpio 21${\n}gpio: { 21 -> led@0 }
    Boot Program                    loop: b loop
    # An input is pulled up after a reset
    ${state}=                       Execute Command  gpio.led State
    Should Contain                  ${state}  True

    Execute Command                 gpio WriteDoubleWord ${GPIO_SET_OUTPUT} ${{ 1 << 21 }}
    ${state}=                       Execute Command  gpio.led State
    Should Contain                  ${state}  False

    Execute Command                 gpio WriteDoubleWord ${GPIO_SET_HIGH} ${{ 1 << 21 }}
    ${state}=                       Execute Command  gpio.led State
    Should Contain                  ${state}  True
    Register Should Be              gpio  ${GPIO_LEVELS}  0
    Execute Command                 gpio WriteDoubleWord ${GPIO_ENABLE_INPUT} ${{ 1 << 21 }}
    Register Should Be              gpio  ${GPIO_LEVELS}  ${{ 1 << 21 }}

    Execute Command                 gpio WriteDoubleWord ${GPIO_SET_LOW} ${{ 1 << 21 }}
    ${state}=                       Execute Command  gpio.led State
    Should Contain                  ${state}  False
    Register Should Be              gpio  ${GPIO_LEVELS}  0

    Execute Command                 gpio WriteDoubleWord ${GPIO_SET_INPUT} ${{ 1 << 21 }}
    Register Should Be              gpio  ${GPIO_SET_OUTPUT}  0
    Register Should Be              gpio  ${GPIO_LEVELS}  ${{ 1 << 21 }}

    Execute Command                 machine Reset
    Run For Milliseconds            1
    ${state}=                       Execute Command  gpio.led State
    Should Contain                  ${state}  True

GPIO Input Should Have Level Of Its Pull Until It Is Driven
    Create Machine
    Register Should Be              gpio  ${GPIO_LEVELS}  0
    Execute Command                 gpio WriteDoubleWord ${GPIO_ENABLE_INPUT} 0xFF00
    Register Should Be              gpio  ${GPIO_LEVELS}  0xFF00
    # Pin 9 is pulled up, 10 down, 15 up
    Execute Command                 sysctrl WriteDoubleWord ${GPIO_PULLS_8_TO_15} 0x70000150
    Register Should Be              gpio  ${GPIO_LEVELS}  ${{ 1 << 15 | 1 << 9 }}

    Execute Command                 gpio OnGPIO 9 false
    Execute Command                 gpio OnGPIO 10 true
    Register Should Be              gpio  ${GPIO_LEVELS}  ${{ 1 << 15 | 1 << 10 }}

GPIO Should Interrupt On Change Of Pull
    Create Machine
    Execute Command                 gpio WriteDoubleWord ${GPIO_ENABLE_INPUT} ${{ 1 << 9 }}
    Execute Command                 gpio WriteDoubleWord ${GPIO_ENABLE_INTERRUPT} ${{ 1 << 9 }}
    Interrupt Should Be Unset       gpio

    Execute Command                 sysctrl WriteDoubleWord ${GPIO_PULLS_8_TO_15} 0x66666626
    Interrupt Should Be Set         gpio

GPIO Should Latch Edges
    Create Machine
    Execute Command                 gpio OnGPIO 5 true
    Execute Command                 gpio WriteDoubleWord ${GPIO_ENABLE_INPUT} 0x20
    Execute Command                 gpio WriteDoubleWord ${GPIO_ENABLE_INTERRUPT} 0x20

    # A falling edge, as after a reset
    Execute Command                 gpio OnGPIO 5 false
    Interrupt Should Be Set         gpio
    Register Should Be              gpio  ${GPIO_INTERRUPT_STATUS}  0x20
    Interrupt Should Be Unset After Clearing  gpio  ${GPIO_CLEAR_INTERRUPT}  0x20
    Execute Command                 gpio OnGPIO 5 true
    Interrupt Should Be Unset       gpio

    Execute Command                 gpio WriteDoubleWord ${GPIO_ACTIVE_HIGH} 0x20
    Execute Command                 gpio OnGPIO 5 false
    Interrupt Should Be Unset       gpio
    Execute Command                 gpio OnGPIO 5 true
    Interrupt Should Be Set         gpio
    Interrupt Should Be Unset After Clearing  gpio  ${GPIO_CLEAR_INTERRUPT}  0x20

    Execute Command                 gpio WriteDoubleWord ${GPIO_BOTH_EDGES} 0x20
    Execute Command                 gpio OnGPIO 5 false
    Interrupt Should Be Set         gpio
    Interrupt Should Be Unset After Clearing  gpio  ${GPIO_CLEAR_INTERRUPT}  0x20
    Execute Command                 gpio OnGPIO 5 true
    Interrupt Should Be Set         gpio
    Interrupt Should Be Unset After Clearing  gpio  ${GPIO_CLEAR_INTERRUPT}  0x20

    # A pin with the interrupt disabled latches too
    Execute Command                 gpio WriteDoubleWord ${GPIO_DISABLE_INTERRUPT} 0x20
    Execute Command                 gpio OnGPIO 5 false
    Interrupt Should Be Unset       gpio
    Register Should Be              gpio  ${GPIO_INTERRUPT_STATUS}  0x20
    Execute Command                 gpio WriteDoubleWord ${GPIO_ENABLE_INTERRUPT} 0x20
    Interrupt Should Be Set         gpio

GPIO Should Take Disabled Input For Low
    Create Machine
    Execute Command                 gpio WriteDoubleWord ${GPIO_ENABLE_INPUT} 0x20
    Register Should Be              gpio  ${GPIO_LEVELS}  0x20
    Register Should Be              gpio  ${GPIO_INTERRUPT_STATUS}  0

    Execute Command                 gpio WriteDoubleWord ${GPIO_DISABLE_INPUT} 0x20
    Register Should Be              gpio  ${GPIO_LEVELS}  0
    Register Should Be              gpio  ${GPIO_INTERRUPT_STATUS}  0x20

GPIO Level Interrupt Should Last Until Level Is Gone And It Is Cleared
    Create Machine
    Execute Command                 gpio OnGPIO 5 true
    FOR  ${register}  IN  ${GPIO_ENABLE_INPUT}  ${GPIO_LEVEL_TRIGGERED}  ${GPIO_ENABLE_INTERRUPT}
        Execute Command             gpio WriteDoubleWord ${register} 0x20
    END
    Register Should Be              gpio  ${GPIO_EDGE_TRIGGERED}  0xFFFFFFDF
    Register Should Be              gpio  ${GPIO_LEVEL_TRIGGERED}  0x20
    Interrupt Should Be Unset       gpio

    Execute Command                 gpio OnGPIO 5 false
    Execute Command                 gpio WriteDoubleWord ${GPIO_CLEAR_INTERRUPT} 0x20
    Interrupt Should Be Set         gpio
    Execute Command                 gpio OnGPIO 5 true
    Interrupt Should Be Set         gpio
    Interrupt Should Be Unset After Clearing  gpio  ${GPIO_CLEAR_INTERRUPT}  0x20

GPIO Interrupt Should Outlast Software Reset
    Create Machine
    # The interrupt is Secure, so only the core sees it pending
    ${program}=                     Catenate  SEPARATOR=\n
    ...                             ldr r0, =${NVIC_PENDING}
    ...                             ldr r1, =${COUNTER}
    ...                             loop:
    ...                             ldr r2, [r0]
    ...                             str r2, [r1]
    ...                             b loop
    Boot Program                    ${program}
    Execute Command                 gpio WriteDoubleWord ${GPIO_SET_HIGH} 1
    Execute Command                 gpio WriteDoubleWord ${GPIO_ENABLE_INPUT} 0x220
    Execute Command                 gpio WriteDoubleWord ${GPIO_ENABLE_INTERRUPT} 0x20
    Execute Command                 gpio OnGPIO 5 false
    Execute Command                 sysctrl WriteDoubleWord ${GPIO_PULLS_8_TO_15} 0x66666626
    Register Should Be              gpio  ${GPIO_LEVELS}  0

    Execute Command                 sysbus WriteDoubleWord ${AIRCR} 0x05FA0004
    Run For Milliseconds            1
    Register Should Be              gpio  ${GPIO_INTERRUPT_STATUS}  0x220
    Register Should Be              gpio  ${GPIO_OUTPUT_LATCH}  1
    # Pin 9 is pulled up again
    Register Should Be              gpio  ${GPIO_LEVELS}  0x200
    Register Should Be              sysbus  ${COUNTER}  1

Timer Should Count Down And Go On From Load Or From Top
    Create Machine
    Boot Program                    loop: b loop
    FOR  ${mode}  ${next}  IN
    ...  ${TIMER_PERIODIC}  159
    ...  ${TIMER_FREE_RUNNING}  0xFFFFFFFF
        Execute Command             timer32k0 WriteDoubleWord ${TIMER_LOAD} 159
        Register Should Be          timer32k0  ${TIMER_VALUE}  159
        Execute Command             timer32k0 WriteDoubleWord ${TIMER_CONTROL} ${mode}

        # 160 ticks of 16 kHz
        Run For Milliseconds        5.03
        Register Should Be          timer32k0  ${TIMER_VALUE}  79
        Run For Milliseconds        4.95
        Interrupt Should Be Unset   timer32k0
        Run For Milliseconds        0.03
        Interrupt Should Be Set     timer32k0
        Register Should Be          timer32k0  ${TIMER_VALUE}  ${next}
        Interrupt Should Be Unset After Clearing  timer32k0  ${TIMER_CLEAR}  1
        Execute Command             timer32k0 WriteDoubleWord ${TIMER_CONTROL} 0
    END

Resets Should Leave Their Causes
    Create Machine
    Boot Program                    loop: b loop
    Register Should Be              dpd  ${RESET_CAUSE}  0x701

    Reset Should Leave              sysbus WriteDoubleWord ${AIRCR} 0x05FA0004  0x720  0x415A5550  1
    Reset Should Leave              dpd PinReset  0x702  0  0
    Reset Should Leave              dpd PowerOnReset  0x701  0  0
    Reset Should Leave              machine Reset  0x701  0  0

Watchdog Should Reset Unless Kicked
    Create Machine
    Boot Program                    loop: b loop
    Execute Command                 dpd WriteDoubleWord ${CLEAR_RESET_CAUSE} 1
    Execute Command                 dpd WriteDoubleWord ${RETENTION} 0x415A5550
    Execute Command                 gpio WriteDoubleWord ${GPIO_SET_OUTPUT} 1
    # 10 ms of ticks of 32 us
    Execute Command                 watchdog WriteDoubleWord ${WATCHDOG_PRESCALE} 1023
    Execute Command                 watchdog WriteDoubleWord ${WATCHDOG_WINDOW} 312
    Execute Command                 watchdog WriteDoubleWord ${WATCHDOG_CONTROL} 0x80
    FOR  ${i}  IN RANGE  3
        Run For Milliseconds        8.01
        Register Should Be          watchdog  ${WATCHDOG_VALUE}  61
        Execute Command             watchdog WriteDoubleWord ${WATCHDOG_KICK} 0xA5A5
    END
    Register Should Be              dpd  ${RESET_CAUSE}  0x700

    # Only the right value counts
    Run For Milliseconds            8
    Execute Command                 watchdog WriteDoubleWord ${WATCHDOG_KICK} 0x5A5A
    Run For Milliseconds            1.9
    Register Should Be              dpd  ${RESET_CAUSE}  0x700
    Run For Milliseconds            0.2
    Register Should Be              dpd  ${RESET_CAUSE}  0x710
    Register Should Be              dpd  ${RETENTION}  0x415A5550
    Register Should Be              gpio  ${GPIO_SET_OUTPUT}  1
    Register Should Be              watchdog  ${WATCHDOG_CONTROL}  0

RTC Should Keep Calendar
    Create Machine
    Boot Program                    loop: b loop
    Calendar Should Be              0x00  0x01  0x01  0x00  0x00  0x00
    Set Calendar                    0x24  0x02  0x28  0x23  0x59  0x59  millisecond=0x750
    Run For Milliseconds            249.5
    Calendar Should Be              0x24  0x02  0x28  0x23  0x59  0x59
    Register Should Be              rtc  ${RTC_MILLISECOND}  0x999
    Run For Milliseconds            1
    Calendar Should Be              0x24  0x02  0x29  0x00  0x00  0x00

    Execute Command                 sysbus WriteDoubleWord ${AIRCR} 0x05FA0004
    Run For Milliseconds            1
    Calendar Should Be              0x24  0x02  0x29  0x00  0x00  0x00
    Execute Command                 dpd PinReset
    Run For Milliseconds            1
    Calendar Should Be              0x00  0x01  0x01  0x00  0x00  0x00

RTC Should Interrupt At Alarm
    Create Machine
    Boot Program                    loop: b loop
    Set Calendar                    0x24  0x12  0x31  0x23  0x59  0x59  millisecond=0x850
    Write Date                      ${RTC_ALARM}  0x25  0x01  0x01  0x00  0x00  0x00
    Execute Command                 rtc WriteDoubleWord ${RTC_ALARM_MILLISECOND} 0x100
    Execute Command                 rtc WriteDoubleWord ${RTC_INTERRUPT_CONTROL} ${RTC_COMBINED_INTERRUPT}
    Execute Command                 rtc WriteDoubleWord ${RTC_LOAD} 2

    Run For Milliseconds            249.9
    Interrupt Should Be Unset       rtc
    Run For Milliseconds            0.2
    Interrupt Should Be Set         rtc
    Register Should Be              rtc  ${RTC_INTERRUPT_STATUS}  ${RTC_COMBINED_INTERRUPT}
    Register Should Be              rtc  ${RTC_MILLISECOND}  0x100
    Interrupt Should Be Unset After Clearing  rtc  ${RTC_INTERRUPT_CLEAR}  0xFF

    # An alarm in the past doesn't fire
    Run For Milliseconds            1
    Execute Command                 rtc WriteDoubleWord ${RTC_LOAD} 2
    Run For Milliseconds            1
    Interrupt Should Be Unset       rtc
