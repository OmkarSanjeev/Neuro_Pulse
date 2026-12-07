# LMS Adaptive Filter RTL: Short Report

**Module:** `lms_adaptive_filter`  
**Source:** NeuroPulse project report, Appendix B.3, printed pages 40–41.

## Purpose

The module estimates motion noise correlated with an accelerometer reference, subtracts that estimate from the PPG signal, and adapts its filter weights as new samples arrive.

## Inputs and outputs

- `desired_in`: PPG sample to be cleaned.
- `reference_in`: motion-reference sample.
- `sample_valid`: indicates that a new input sample is available.
- `cleaned_out`: filtered PPG output.
- `cleaned_valid`: indicates that the output is ready.

In the integrated design, `reference_in` is connected to the MPU6050 Z-axis sample.

## Important code sections

### Filter parameters and stored state

```verilog
parameter DATA_WIDTH = 16,
parameter FRAC_BITS = 8,
parameter TAPS = 4,
parameter MU_SHIFT = 7
```

The filter has four taps and uses 16-bit Q8.8 values. `MU_SHIFT = 7` sets the adaptation step size to approximately `1/128`.

```verilog
reg signed [DATA_WIDTH-1:0] ref_line [0:TAPS-1];
reg signed [DATA_WIDTH-1:0] weights [0:TAPS-1];
```

`ref_line` stores the current and delayed reference samples. `weights` stores the coefficients the filter adjusts to model motion noise.

### Estimate the noise

```verilog
wire signed [2*DATA_WIDTH-1:0] mac_product =
    weights[idx] * ref_line[idx];

wire signed [ACC_WIDTH-1:0] estimate_next =
    acc + mac_product_ext;
```

The filter multiplies each reference sample by its corresponding weight and accumulates the products. This estimates the PPG component correlated with motion.

### Subtract the estimate

```verilog
wire signed [ACC_WIDTH-1:0] error_wide =
    desired_ext - (estimate_next >>> FRAC_BITS);
```

This implements the core cancellation step:

```text
e(n) = d(n) - y(n)
```

Here, `desired_in` is `d(n)`, the PPG input; the accumulated estimate is `y(n)`; and the error `e(n)` is the cleaned PPG.

### Update the weights

```verilog
wire signed [2*DATA_WIDTH-1:0] update_product =
    error_reg * ref_line[idx];

wire signed [2*DATA_WIDTH-1:0] scaled_update =
    update_product >>> (FRAC_BITS + MU_SHIFT);

wire signed [ACC_WIDTH-1:0] weight_update_wide =
    weight_ext + scaled_update_ext;
```

This adjusts each weight using the cleaned output and its reference sample. The right shift accounts for the Q8.8 format and the adaptation step size.

### Control sequence

```verilog
IDLE:   // capture the input and shift the reference history
MAC:    // accumulate the weighted reference samples
UPDATE: // update the filter weights
DONE:   // publish the cleaned output
```

The state machine processes the taps in sequence, then asserts `cleaned_valid` when `cleaned_out` is ready.

## Summary and implementation notes

The LMS module uses the accelerometer reference to estimate motion-correlated noise and subtract it from the PPG. Its output feeds the peak detector.

The integrated design uses only the MPU6050 **Z-axis** as the reference, so the report should not imply that this filter uses the full three-axis motion vector. The RTL also defines separate multiplication expressions for the noise estimate and weight update; confirm any claim of multiplier reuse against Quartus synthesis results. The report does not provide a measured SNR improvement, so the filter's noise-reduction benefit remains unquantified.
