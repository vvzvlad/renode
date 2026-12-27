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
