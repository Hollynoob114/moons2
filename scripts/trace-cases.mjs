// Reproduce the independent review's in-budget skew-k3.json without storing
// 197 KB of coordinates. The last line has one fewer point to fit the target.
export function skewRequest(max_trace_events=512, max_results=3) {
  const shapes=Array.from({length:256},(_,j)=>({
    type:"polyline",
    coordinates:Array.from({length:j===255?31:32},(_,i)=>{
      const half=16+j/25+0.021*(2.2**(-i));
      return [i%2 ? half : -half,0];
    })
  }));
  return {shapes,queries:[{type:"closest_edge",coordinates:[0,0],max_results}],
    adaptive:true,cell_level:12,include_stats:true,include_trace:true,max_trace_events};
}

// Face 1 is separated from the target on face 0 by pi/4.
export const fixedLowerRequest = {
  shapes:[{type:"point",coordinates:[90,0]}],
  queries:[{type:"closest_edge",coordinates:[0,0],max_results:1}],
  adaptive:false,cell_level:0,include_stats:true,include_trace:true
};
