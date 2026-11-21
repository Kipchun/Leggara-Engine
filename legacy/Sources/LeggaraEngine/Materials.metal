// Generated from Shaders/Materials.slang by Scripts/build_shaders.py. Do not edit:
// change the .slang file and run the script again.
#include <metal_stdlib>
#include <metal_math>
#include <metal_texture>
using namespace metal;

namespace generate_material {
constant array<float, int(6)> bumpStrength_0 = { { 3.0f, 5.0f, 1.2000000476837158f, 3.0f, 1.5f, 0.80000001192092896f } };
int2 wrap2_0(int2 c_0, int period_0)
{
    int2 _S1 = int2(period_0) ;
    int2 _S2 = c_0 % _S1;
    int2 _S3 = (_S2 + _S1) % _S1;
    return _S3;
}

float2 hash22_0(int2 c_1)
{
    uint2 v_0 = (as_type<uint2>((c_1))) * uint2(1597334673U, 3812015801U);
    uint n_0 = ((v_0.x) ^ (v_0.y)) * 1597334673U;
    return float2(float(n_0), float((n_0 ^ (n_0 >> 15U)) * 2654435761U)) * float2(2.32830643653869629e-10f) ;
}

float pnoise_0(float2 uv_0, int period_1)
{
    float2 p_0 = uv_0 * float2(float(period_1)) ;
    float2 i_0 = floor(p_0);
    float2 f_0 = p_0 - i_0;
    float2 u_0 = f_0 * f_0 * f_0 * (f_0 * (f_0 * float2(6.0f)  - float2(15.0f) ) + float2(10.0f) );
    int2 _S4 = int2(i_0);
    thread array<float, int(4)> r_0;
    int k_0 = int(0);
    for(;;)
    {
        if(k_0 < int(4))
        {
        }
        else
        {
            break;
        }
        int2 o_0 = int2(k_0 & int(1), k_0 >> 1U);
        int2 _S5 = wrap2_0(_S4 + o_0, period_1);
        float a_0 = hash22_0(_S5).x * 2.0f * 3.1415927410125732f;
        r_0[k_0] = dot(float2(cos(a_0), sin(a_0)), f_0 - float2(o_0));
        k_0 = k_0 + int(1);
    }
    float _S6 = u_0.x;
    return mix(mix(r_0[int(0)], r_0[int(1)], _S6), mix(r_0[int(2)], r_0[int(3)], _S6), u_0.y);
}

float pfbm_0(float2 uv_1, int period_2, int octaves_0)
{
    int i_1 = int(0);
    float amp_0 = 0.5f;
    int _S7 = period_2;
    float sum_0 = 0.0f;
    float norm_0 = 0.0f;
    for(;;)
    {
        if(i_1 < octaves_0)
        {
        }
        else
        {
            break;
        }
        float _S8 = pnoise_0(uv_1, _S7);
        float sum_1 = sum_0 + amp_0 * _S8;
        float norm_1 = norm_0 + amp_0;
        float amp_1 = amp_0 * 0.5f;
        int _S9 = _S7 * int(2);
        i_1 = i_1 + int(1);
        amp_0 = amp_1;
        _S7 = _S9;
        sum_0 = sum_1;
        norm_0 = norm_1;
    }
    return saturate(sum_0 / norm_0 * 0.89999997615814209f + 0.5f);
}

float2 pworley_0(float2 uv_2, int period_3)
{
    float2 p_1 = uv_2 * float2(float(period_3)) ;
    float2 i_2 = floor(p_1);
    float2 _S10 = p_1 - i_2;
    int2 _S11 = int2(i_2);
    float f1_0 = 8.0f;
    float f2_0 = 8.0f;
    int y_0 = int(-1);
    for(;;)
    {
        if(y_0 <= int(1))
        {
        }
        else
        {
            break;
        }
        float f1_1 = f1_0;
        float f2_1 = f2_0;
        int x_0 = int(-1);
        for(;;)
        {
            if(x_0 <= int(1))
            {
            }
            else
            {
                break;
            }
            int2 o_1 = int2(x_0, y_0);
            float2 _S12 = float2(o_1);
            int2 _S13 = wrap2_0(_S11 + o_1, period_3);
            float d_0 = length(_S12 + hash22_0(_S13) - _S10);
            if(d_0 < f1_1)
            {
                float _S14 = f1_1;
                f1_1 = d_0;
                f2_1 = _S14;
            }
            else
            {
                float f2_2;
                if(d_0 < f2_1)
                {
                    f2_2 = d_0;
                }
                else
                {
                    f2_2 = f2_1;
                }
                f2_1 = f2_2;
            }
            x_0 = x_0 + int(1);
        }
        int _S15 = y_0 + int(1);
        f1_0 = f1_1;
        f2_0 = f2_1;
        y_0 = _S15;
    }
    return float2(f1_0, f2_0);
}

float materialAt_0(uint layer_0, float2 uv_3, float3 thread* albedo_0, float thread* roughness_0)
{
    switch(layer_0)
    {
    case 0U:
        {
            float clumps_0 = pfbm_0(uv_3, int(24), int(4));
            float blades_0 = pfbm_0(uv_3, int(160), int(2));
            float h_0 = 0.55000001192092896f * clumps_0 + 0.44999998807907104f * blades_0;
            *albedo_0 = mix(float3(0.2199999988079071f, 0.30000001192092896f, 0.10999999940395355f), float3(0.31999999284744263f, 0.40999999642372131f, 0.17000000178813934f), float3(h_0) );
            *roughness_0 = 0.85000002384185791f;
            return h_0;
        }
    case 1U:
        {
            float2 w_0 = pworley_0(uv_3, int(7));
            float cracks_0 = smoothstep(0.0f, 0.11999999731779099f, w_0.y - w_0.x);
            float base_0 = pfbm_0(uv_3, int(6), int(6));
            float strata_0 = 0.5f + 0.5f * sin((uv_3.y * 10.0f + base_0 * 1.5f) * 6.2831854820251465f);
            float h_1 = base_0 * 0.5f + cracks_0 * 0.34999999403953552f + strata_0 * 0.15000000596046448f;
            *albedo_0 = mix(mix(float3(0.33000001311302185f, 0.31000000238418579f, 0.28999999165534973f), float3(0.55000001192092896f, 0.51999998092651367f, 0.47999998927116394f), float3(base_0) ), float3(0.51999998092651367f, 0.44999998807907104f, 0.37999999523162842f), float3((strata_0 * 0.30000001192092896f)) ) * float3(mix(0.55000001192092896f, 1.0f, cracks_0)) ;
            *roughness_0 = mix(0.92000001668930054f, 0.69999998807907104f, cracks_0);
            return h_1;
        }
    case 2U:
        {
            float _S16 = pfbm_0(uv_3, int(4), int(3));
            float _S17 = _S16 * 2.0f;
            float _S18 = pfbm_0(uv_3, int(8), int(2));
            float ripples_0 = 0.5f + 0.5f * sin((uv_3.x * 14.0f + uv_3.y * 3.0f + (_S17 + _S18 * 0.60000002384185791f)) * 6.2831854820251465f);
            float _S19 = pfbm_0(uv_3, int(3), int(3));
            float ripples_1 = ripples_0 * smoothstep(0.34999999403953552f, 0.75f, _S19);
            float grain_0 = pfbm_0(uv_3, int(256), int(1));
            float _S20 = ripples_1 * 0.34999999403953552f + grain_0 * 0.40000000596046448f;
            float _S21 = pfbm_0(uv_3, int(12), int(3));
            float h_2 = _S20 + _S21 * 0.25f;
            *albedo_0 = float3(0.74000000953674316f, 0.6600000262260437f, 0.47999998927116394f) * float3((0.89999997615814209f + 0.20000000298023224f * grain_0))  * float3((0.97000002861022949f + 0.039999999105930328f * ripples_1)) ;
            *roughness_0 = 0.92000001668930054f;
            return h_2;
        }
    case 3U:
        {
            float2 w_1 = pworley_0(uv_3, int(20));
            float pebble_0 = 1.0f - smoothstep(0.15000000596046448f, 0.44999998807907104f, w_1.x);
            float soil_0 = pfbm_0(uv_3, int(16), int(4));
            float _S22 = pebble_0 * 0.69999998807907104f;
            float h_3 = _S22 + soil_0 * 0.30000001192092896f;
            *albedo_0 = mix(float3(0.33000001311302185f, 0.27000001072883606f, 0.18999999761581421f) * float3((0.85000002384185791f + 0.30000001192092896f * soil_0)) , float3(0.43999999761581421f, 0.40999999642372131f, 0.36000001430511475f), float3(_S22) );
            *roughness_0 = mix(0.87999999523162842f, 0.60000002384185791f, pebble_0);
            return h_3;
        }
    case 5U:
        {
            float grain_1 = pfbm_0(uv_3, int(256), int(1));
            float _S23 = grain_1 * 0.5f;
            float _S24 = pfbm_0(uv_3, int(12), int(3));
            float h_4 = _S23 + _S24 * 0.5f;
            *albedo_0 = float3(0.46000000834465027f, 0.40000000596046448f, 0.30000001192092896f) * float3((0.89999997615814209f + 0.20000000298023224f * grain_1)) ;
            *roughness_0 = 0.5f;
            return h_4;
        }
    default:
        {
            float drifts_0 = pfbm_0(uv_3, int(4), int(5));
            float fine_0 = pfbm_0(uv_3, int(128), int(2));
            float h_5 = drifts_0 * 0.80000001192092896f + fine_0 * 0.20000000298023224f;
            *albedo_0 = float3(0.89999997615814209f, 0.93000000715255737f, 0.97000002861022949f) * float3((0.93999999761581421f + 0.059999998658895493f * drifts_0)) ;
            *roughness_0 = 0.44999998807907104f;
            return h_5;
        }
    }
}

struct KernelContext_0
{
    texture2d_array<float, access::write> albedoOut_0;
    texture2d_array<float, access::write> surfaceOut_0;
};

[[kernel]] void generate_material(uint3 gid_0 [[thread_position_in_grid]], texture2d_array<float, access::write> albedoOut_1 [[texture(0)]], texture2d_array<float, access::write> surfaceOut_1 [[texture(1)]])
{
    thread KernelContext_0 kernelContext_0;
    (&kernelContext_0)->albedoOut_0 = albedoOut_1;
    (&kernelContext_0)->surfaceOut_0 = surfaceOut_1;
    thread uint size_0;
    thread uint height_0;
    thread uint layers_0;
    (*((&size_0)) = (albedoOut_1).get_width(0)),(*((&height_0)) = (albedoOut_1).get_height(0)),(*((&layers_0)) = (albedoOut_1).get_array_size());
    bool _S25;
    if((gid_0.x) >= size_0)
    {
        _S25 = true;
    }
    else
    {
        _S25 = (gid_0.y) >= size_0;
    }
    if(_S25)
    {
        return;
    }
    uint layer_1 = gid_0.z;
    uint2 _S26 = gid_0.xy;
    float2 _S27 = float2(0.5f) ;
    float2 uv_4 = (float2(_S26) + _S27) / float2(float(size_0)) ;
    float e_0 = 1.0f / float(size_0);
    thread float3 albedo_1;
    thread float roughness_1;
    float h_6 = materialAt_0(layer_1, uv_4, &albedo_1, &roughness_1);
    float2 _S28 = float2(e_0, 0.0f);
    thread float3 tmpA_0;
    thread float tmpR_0;
    float hx0_0 = materialAt_0(layer_1, fract(uv_4 - _S28), &tmpA_0, &tmpR_0);
    float hx1_0 = materialAt_0(layer_1, fract(uv_4 + _S28), &tmpA_0, &tmpR_0);
    float2 _S29 = float2(0.0f, e_0);
    float hy0_0 = materialAt_0(layer_1, fract(uv_4 - _S29), &tmpA_0, &tmpR_0);
    float hy1_0 = materialAt_0(layer_1, fract(uv_4 + _S29), &tmpA_0, &tmpR_0);
    float3 n_1 = normalize(float3(- (hx1_0 - hx0_0) * 0.5f * bumpStrength_0[layer_1] * 10.0f, - (hy1_0 - hy0_0) * 0.5f * bumpStrength_0[layer_1] * 10.0f, 1.0f));
    uint2 _S30 = uint3(_S26, layer_1).xy;
    (&kernelContext_0)->albedoOut_0.write(float4(albedo_1, 1.0f),_S30,layer_1);
    (&kernelContext_0)->surfaceOut_0.write(float4(n_1.xy * _S27 + _S27, roughness_1, h_6),_S30,layer_1);
    return;
}
} // namespace generate_material
